{
  config,
  lib,
  pkgs,
  ...
}:
let
  stub =
    config.system.build.ukiStub or "${config.systemd.package}/lib/systemd/boot/efi/linuxx64.efi.stub";
  # The native UKI references the toplevel, which itself contains this hook.
  # Read the target generation at activation to avoid a dependency cycle.
  installer = pkgs.writeShellApplication {
    name = "install-uki";
    runtimeInputs = with pkgs; [
      coreutils
      util-linux
      binutils-unwrapped
    ];
    text = ''
      esp=${lib.escapeShellArg config.fileSystems."/boot".device}
      test "$(findmnt -nro SOURCE -M /boot)" -ef "$esp"
      system=$(readlink -e "$1")
      test -x "$system/init"
      dir=/boot/EFI/Linux
      mkdir -p "$dir"
      cd "$dir"
      exec 9>/run/install-uki.lock
      flock 9

      tmp=$(mktemp -d)
      trap 'rm -rf "$tmp"' EXIT
      generation() {
        objcopy -O binary -j .cmdline "$1" "$tmp/cmdline"
        cmd=$(tr -d '\0' < "$tmp/cmdline")
        init=''${cmd%% *}
        test "''${init#init=}" != "$init"
        dirname "''${init#init=}"
      }

      if test -f nixos.efi; then
        old=$(generation nixos.efi)
        test -x "$old/init"
        if test "$old" = "$system"; then exit 0; fi
      fi
      ${pkgs.systemdUkify}/lib/systemd/ukify build \
        --linux="$system/kernel" --initrd="$system/initrd" \
        --stub="${stub}" \
        --os-release="@$system/etc/os-release" \
        --uname=${config.boot.kernelPackages.kernel.modDirVersion} \
        --cmdline="init=$system/init $(cat "$system/kernel-params")" \
        --output="$tmp/new.efi"
      test "$(generation "$tmp/new.efi")" = "$system"
      if test -f nixos.efi; then
        ln -sfnT "$old" /nix/var/nix/gcroots/${config.networking.hostName}-previous
        cp nixos.efi .previous.tmp
        mv -f .previous.tmp nixos-previous.efi
        sync -f .
      fi
      cp "$tmp/new.efi" .nixos.tmp
      sync -f .
      mv -f .nixos.tmp nixos.efi
      sync -f .
    '';
  };
in
{
  boot.uki = {
    settings.UKI.Stub = toString stub;
    name = "nixos";
    version = null;
  };
  boot.loader = {
    systemd-boot.enable = lib.mkForce false;
    grub.enable = false;
    external = {
      enable = true;
      installHook = "${installer}/bin/install-uki";
    };
  };
}
