#!/usr/bin/env bash
set -euo pipefail
efi=$(realpath "$1")
key=$(realpath "$2")
tools=$(realpath "$3")
export PATH="$tools/bin:$PATH"
work=$(mktemp -d)
pid=
cleanup() {
  if [[ -n $pid ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true; fi
  if [[ -f serial ]]; then tail -40 serial; fi
  rm -rf -- "$work"
}
cd "$work"
trap cleanup EXIT
bytes=$(stat -c%s "$efi")
(( bytes < 4294967296 ))
size=$((bytes / 1048576 + 64))
truncate -s "$((size+2))M" esp.raw
sgdisk -n "1:2048:+${size}M" -t 1:ef00 esp.raw
mkfs.fat -F32 --offset=2048 esp.raw "$((size*1024))"
fat=esp.raw@@1048576
mmd -i "$fat" ::EFI ::EFI/BOOT
mcopy -i "$fat" "$efi" ::EFI/BOOT/BOOTX64.EFI
mdir -i "$fat" ::EFI/BOOT
port=$((20000 + RANDOM))
remote() {
  timeout 30 ssh -F /dev/null -i "$key" -oIdentitiesOnly=yes -oIdentityAgent=none -oBatchMode=yes \
    -oConnectTimeout=2 -oStrictHostKeyChecking=no -oUserKnownHostsFile=/dev/null \
    -oLogLevel=ERROR -p "$port" share@127.0.0.1 "$@"
}
for mode in absent blank invalid ntfs; do
  extra=()
  rounds=2
  if [[ $mode != absent ]]; then
    rm -f data.raw
    truncate -s 128M data.raw
    extra=(-drive file=data.raw,format=raw,if=virtio)
    if [[ $mode == invalid ]]; then mkfs.fat -n SHARE data.raw; fi
    if [[ $mode == ntfs ]]; then mkntfs -FQ -L SHARE data.raw; else rounds=1; fi
  fi
  echo "Testing $mode"
  start=$(date +%s%3N)
  qemu-system-x86_64 -machine q35,accel=kvm -cpu host -smp 2 -m 3072 \
    -bios "$tools/FV/OVMF.fd" -display none -serial file:serial -monitor none \
    -drive file=esp.raw,format=raw,if=virtio,readonly=on "${extra[@]}" \
    -nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:"$port"-:22 &
  pid=$!
  old=
  for ((i=1; i<=rounds; i++)); do
    while true; do
      kill -0 "$pid"
      (( $(date +%s%3N) - start < 90000 ))
      if id=$(remote cat /proc/sys/kernel/random/boot_id 2>/dev/null) && [[ -n $id && $id != "$old" ]]; then break; fi
      sleep .25
    done
    echo "$mode $i $id SSH_ms=$(( $(date +%s%3N) - start ))"
    old=$id
    remote "bash -se -- $mode $i" <<'GUEST'
test "$(cat /proc/1/comm)" = systemd
test "$(id -un)" = share
test "$(hostname)" = ramuki
test -d /sys/firmware/efi
state=$(systemctl is-system-running --wait || true)
echo "$state"
if [[ $1 == invalid ]]; then
  test "$state" = degraded
  test "$(systemctl --failed --no-legend --plain | awk '{print $1}')" = home-share.mount
else
  test "$state" = running
fi
ip -4 route | grep "^default .*proto dhcp"
lsblk -o NAME,TYPE,FSTYPE,SIZE
for m in / /nix/.ro-store /nix/.rw-store /nix/store /home/share; do findmnt -T "$m" -no TARGET,SOURCE,FSTYPE,OPTIONS; done
sudo losetup -l | grep squashfs.img
grep -E 'MemTotal|MemAvailable|Shmem:' /proc/meminfo
systemd-analyze time
test "$(findmnt -T / -no FSTYPE)" = tmpfs
test "$(findmnt -T /nix/.ro-store -no FSTYPE)" = squashfs
test "$(findmnt -T /nix/.rw-store -no FSTYPE)" = tmpfs
test "$(findmnt -fT /nix/store -no FSTYPE)" = overlay
test -z "$(sudo find /nix/.rw-store/store -name '*-uki-probe' -print -quit)"
echo volatile > /tmp/uki-probe
path=$(sudo nix-store --add /tmp/uki-probe)
sudo grep -x volatile "/nix/.rw-store/store/$(basename "$path")"
if [[ $1 == ntfs ]]; then
  test "$(findmnt -T "$HOME" -no FSTYPE)" = ntfs3
  if [[ $2 == 1 ]]; then echo persisted > "$HOME/probe"; sync; fi
  grep -x persisted "$HOME/probe"
else
  test "$(findmnt -T "$HOME" -no FSTYPE)" = tmpfs
fi
GUEST
    start=$(date +%s%3N)
    if (( i < rounds )); then action=reboot; else action=poweroff; fi
    # Let SSH disconnect before shutdown and avoid polling the old sshd.
    remote "sudo systemd-run --quiet --on-active=1s \$(command -v systemctl) $action"
    sleep 2
  done
  timeout 30 tail --pid="$pid" -f /dev/null
  wait "$pid"
  pid=
  rm serial
done
