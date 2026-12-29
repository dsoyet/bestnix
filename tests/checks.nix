systems:
let
  intel = systems.me4p;
  amd = systems.rar8x;
  inherit (intel) pkgs;
  inherit (pkgs) lib;
  kernel = intel.config.boot.kernelPackages.kernel.modDirVersion;
  # Synthetic inventory for evaluation only. Never install these closures.
  gpu = {
    bdf = "ffff:fe:00.0";
    id = "ffff:1234";
  };
  audio = {
    bdf = "ffff:fe:00.1";
    id = "ffff:5678";
  };
  withExample =
    host: example:
    (host.extendModules {
      modules = [
        {
          disabledModules = [
            ../hosts/me4p-site.nix
            ../hosts/amd-site.nix
          ];
        }
        example
      ];
    }).config;
  i = withExample intel (import ../examples/intel.nix { pf = "ffff:fd:00.0"; });
  a = withExample amd (import ../examples/amd.nix { inherit gpu audio; });
  collision = {
    enable = true;
    disk.path = "/tmp/test.qcow2";
    pci = [ gpu ];
    network.forwards = [
      {
        hostPort = 13389;
        guestPort = 3389;
      }
    ];
    vfIndex = 0;
  };
  bad = withExample intel {
    virtualisation.intelSriov = {
      enable = true;
      pf = "ffff:fd:00.0";
    };
    virtualisation.qemuVMs = {
      reserved = {
        enable = true;
        pci = [ (gpu // { bdf = "ffff:fd:00.0"; }) ];
      };
      first = collision;
      second = collision;
    };
  };
  errors = map (x: x.message) (builtins.filter (x: !x.assertion) bad.assertions);
  rejected = msg: lib.any (lib.hasPrefix msg) errors;
in
{
  lint =
    pkgs.runCommand "lint-virtualisation"
      {
        nativeBuildInputs = [
          pkgs.nixfmt
          pkgs.statix
        ];
      }
      ''
        for src in ${../modules} ${../tests} ${../examples} ${../hosts} ${../flake.nix}; do
          statix check -o errfmt "$src"
          find "$src" -name '*.nix' -print0 | xargs -0 nixfmt --check
        done
        touch "$out"
      '';
  driver = pkgs.runCommand "verify-i915-${kernel}" { nativeBuildInputs = [ pkgs.kmod ]; } ''
    for name in i915 intel_sriov_compat; do
      ko=$(find ${pkgs.i915-sriov}/lib/modules/${kernel} -name "$name.ko")
      test -s "$ko.cer"
      test "$(modinfo -F vermagic "$ko" | cut -d' ' -f1)" = "${kernel}"
    done
    touch "$out"
  '';
  me4p =
    assert intel.config.networking.hostName == "me4p";
    assert !intel.config.boot.loader.systemd-boot.enable;
    assert !intel.config.systemd.services.systemd-boot-random-seed.enable;
    assert intel.config.virtualisation.intelSriov.count == 7;
    assert builtins.length (builtins.attrNames intel.config.virtualisation.qemuVMs) == 7;
    assert lib.all (
      index:
      let
        name = "win-vf${toString index}";
        vm = intel.config.virtualisation.qemuVMs.${name};
      in
      vm.enable
      && !vm.autoStart
      && vm.vfIndex == index
      && vm.disk.path == "/var/lib/qemu/${name}/system.qcow2"
      && vm.disk.base == "/var/lib/qemu/images/windows-11-iot-26h2-base.qcow2"
      && vm.tpm
      && vm.vcpus == 4
      && vm.memoryMiB == 8192
      && lib.elem "user,id=net0,hostfwd=tcp:127.0.0.1:${toString (31022 + index)}-:22,hostfwd=tcp:127.0.0.1:${toString (31389 + index)}-:3389" vm.networkArgs
    ) (lib.range 0 6);
    assert lib.elem "i915.max_vfs=7" intel.config.boot.kernelParams;
    pkgs.runCommand "verify-me4p-uki" { nativeBuildInputs = [ pkgs.binutils-unwrapped ]; } ''
      system=${intel.config.system.build.toplevel}
      "$system/sw/bin/modinfo" -b "$system/kernel-modules" -k ${kernel} -n i915 | grep -F '/updates/'
      objcopy -O binary -j .cmdline ${intel.config.system.build.uki}/nixos.efi cmdline
      grep -aF "init=$system/init " cmdline
      strings -el ${intel.config.system.build.uki}/nixos.efi | grep -Fx '\EFI\Linux\me4p.rnd'
      touch "$out"
    '';
  rar8x =
    assert amd.config.networking.hostName == "rar8x";
    assert !amd.config.boot.loader.systemd-boot.enable;
    assert lib.all
      (
        name:
        let
          guest = amd.config.virtualisation.qemuVMs.${name};
        in
        !guest.autoStart
        && guest.disk.path == "/var/lib/qemu/${name}/system.qcow2"
        && guest.disk.base == "/var/lib/qemu/images/windows-11-iot-26h2-base.qcow2"
        && amd.config.boot.initrd.systemd.services ? "vfio-early-${name}"
      )
      [
        "win-rtx"
        "win-amd"
      ];
    pkgs.runCommand "verify-rar8x-uki" { nativeBuildInputs = [ pkgs.binutils-unwrapped ]; } ''
      objcopy -O binary -j .cmdline ${amd.config.system.build.uki}/nixos.efi cmdline
      grep -aF 'init=${amd.config.system.build.toplevel}/init ' cmdline
      touch "$out"
    '';
  examples =
    assert rejected "Duplicate writable VM disk";
    assert rejected "Duplicate PCI assignment";
    assert rejected "Duplicate VM host port";
    assert rejected "Duplicate Intel VF";
    assert rejected "The Intel PF must remain bound";
    assert lib.elem "user,id=net0,hostfwd=tcp:127.0.0.1:13389-:3389"
      i.virtualisation.qemuVMs.win11.networkArgs;
    assert lib.any (lib.hasPrefix "tap,id=net0,ifname=tap") i.virtualisation.qemuVMs.core.networkArgs;
    pkgs.runCommand "verify-guest-units" { } ''
      intel=${i.system.build.toplevel}
      amd=${a.system.build.toplevel}
      "$intel/sw/bin/modinfo" -b "$intel/kernel-modules" -k ${kernel} -n i915 | grep -F '/updates/'
      for host in "$intel" "$amd"; do
        unit="$host/etc/systemd/system/qemu-vm-win11.service"
        grep -F 'User=qemu-win11' "$unit"
        grep -F '_shutdown win11' "$unit"
        grep -F 'prepare win11' "$unit"
        "$host/sw/bin/vm" --help
      done
      grep 'Requires=.*intel-sriov.service' "$intel/etc/systemd/system/qemu-vm-win11.service"
      grep 'wait-tap' "$intel/etc/systemd/system/qemu-vm-core.service"
      touch "$out"
    '';
  offline =
    pkgs.runCommand "test-qemu-vms"
      {
        nativeBuildInputs = with pkgs; [
          python3
          qemu_kvm
          swtpm
        ];
        OVMF_CODE = pkgs.OVMFFull.firmware;
        OVMF_VARS = pkgs.OVMFFull.variables;
      }
      ''
        cp -r ${../modules} modules
        cp -r ${./.} tests
        install -Dm644 ${../windows/me4p.py} windows/me4p.py
        qemu-system-x86_64 -device help > devices
        grep usb-host devices
        grep vfio-pci devices
        python3 -B -m unittest discover -s tests -v
        touch "$out"
      '';
}
