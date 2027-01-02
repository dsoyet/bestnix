#!/usr/bin/env bash
set -euo pipefail
out=dist/uki
mkdir -p "$out"
public=$(cat "$1")
[[ $public != *$'\n'* && $public == ssh-* ]] || { echo "Expected one OpenSSH public key" >&2; exit 1; }
ssh-keygen -lf "$1" >/dev/null
args=(experiments/uki/default.nix --argstr publicKey "$public" --cores 2 -j 2)
nix-build "${args[@]}" -A uki -A squashfsStore -A toplevel -o "$out/system"
install -m 644 "$out/system/nixos.efi" "$out/BOOTX64.EFI"
stat -Lc '%n %s bytes' "$out/BOOTX64.EFI" "$out/system-2"
nix path-info -S "./$out/system-3"
sha256sum "$out/BOOTX64.EFI"
if [[ $# == 2 ]]; then
  nix-build "${args[@]}" -A tools -o "$out/tools"
  bash experiments/uki/test.sh "$out/BOOTX64.EFI" "$2" "$out/tools"
fi
