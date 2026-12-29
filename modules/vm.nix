{
  config,
  lib,
  pkgs,
  utils,
  ...
}:

let
  inherit (lib) mkOption types;
  opt = type: default: mkOption { inherit type default; };
  path = types.strMatching "/[^,[:cntrl:]]+";
  stateDir = config.virtualisation.qemuStateDirectory;
  vm = types.submodule (
    { name, config, ... }: {
      options = {
        enable = lib.mkEnableOption "this QEMU guest";
        autoStart = opt types.bool false;
        memoryMiB = opt types.ints.positive 4096;
        vcpus = opt types.ints.positive 2;
        sockets = opt types.ints.positive 1;
        threads = opt types.ints.positive 1;
        disk = {
          format = opt (types.enum [
            "qcow2"
            "raw"
          ]) "qcow2";
          sizeGiB = opt types.ints.positive 64;
          base = opt (types.nullOr path) null;
          path = opt path "/var/lib/${stateDir}/${name}/system.${config.disk.format}";
        };
        installISO = opt (types.nullOr path) null;
        virtioISO = opt (types.nullOr path) null;
        tpm = opt types.bool false;
        usb = opt (types.listOf (
          types.submodule {
            options = {
              bus = mkOption { type = types.ints.positive; };
              port = mkOption { type = types.strMatching "[1-9][0-9]*([.][1-9][0-9]*)*"; };
              id = mkOption { type = types.strMatching "[0-9a-f]{4}:[0-9a-f]{4}"; };
            };
          }
        )) [ ];
        vncDisplay = opt (types.nullOr (types.ints.between 0 59635)) null;
        video = opt types.bool true;
        shutdownTimeout = opt types.ints.positive 90;
        extraArgs = opt (types.listOf (
          types.enum [
            "-no-reboot"
            "-S"
          ]
        )) [ ];
      };
    }
  );
  guests = lib.filterAttrs (_: guest: guest.enable) config.virtualisation.qemuVMs;
  all = builtins.attrValues guests;
  usbPort = d: "${toString d.bus}-${d.port}";
  inventory = pkgs.writeText "qemu-vms.json" (
    builtins.toJSON {
      stateRoot = "/var/lib/${stateDir}";
      firmware = pkgs.OVMFFull.firmware;
      variables = pkgs.OVMFFull.variables;
      vms = lib.mapAttrs (_: g: {
        inherit (g)
          disk
          memoryMiB
          vcpus
          sockets
          threads
          installISO
          virtioISO
          tpm
          usb
          vncDisplay
          video
          shutdownTimeout
          extraArgs
          networkArgs
          ;
        hasPCI = g.pci != [ ] || g.vfIndex != null;
      }) guests;
    }
  );
  tools = pkgs.writeShellApplication {
    name = "vm";
    runtimeInputs = [
      pkgs.qemu_kvm
      pkgs.systemd
      pkgs.util-linux
    ]
    ++ lib.optional (lib.any (g: g.tpm) all) pkgs.swtpm;
    text = ''
      exec ${pkgs.python3}/bin/python3 -I ${./vm.py} ${inventory} "$@"
    '';
  };
  service =
    name: g:
    lib.nameValuePair "qemu-vm-${name}" {
      description = "QEMU virtual machine ${name}";
      wantedBy = lib.optional g.autoStart "multi-user.target";
      restartIfChanged = false;
      unitConfig.RequiresMountsFor = utils.escapeSystemdExecArgs (
        lib.filter (p: p != null) [
          g.disk.path
          g.disk.base
          g.installISO
          g.virtioISO
        ]
      );
      serviceConfig = {
        Type = "exec";
        User = "qemu-${name}";
        Group = "qemu-${name}";
        SupplementaryGroups = [ "kvm" ];
        StateDirectory = "${stateDir}/${name}";
        RuntimeDirectory = "qemu-vms/${name}";
        StateDirectoryMode = "0700";
        RuntimeDirectoryMode = "0700";
        UMask = "0077";
        ExecStartPre = lib.mkBefore [ "${tools}/bin/vm _prepare ${name}" ];
        ExecStartPost = "${tools}/bin/vm _ready ${name}";
        ExecStart = "${tools}/bin/vm _launch ${name}";
        ExecStop = "${tools}/bin/vm _shutdown ${name}";
        TimeoutStopSec = g.shutdownTimeout + 10;
        KillMode = "control-group";
        Restart = "no";
        NoNewPrivileges = true;
        PrivateTmp = true;
      };
    };
in
{
  options.virtualisation.qemuStateDirectory = mkOption {
    type = types.strMatching "[a-z][a-z0-9_-]*";
    default = "qemu-vms";
    description = "Directory under /var/lib for guest state and default disks.";
  };
  options.virtualisation.qemuVMs = mkOption {
    type = types.attrsOf vm;
    default = { };
    description = "Local KVM guests managed by systemd and the vm command.";
  };

  config = {
    assertions = [
      {
        assertion = lib.allUnique (map (g: g.disk.path) all);
        message = "Duplicate writable VM disk";
      }
      {
        assertion = lib.allUnique (map usbPort (lib.concatMap (g: g.usb) all));
        message = "Duplicate VM USB port";
      }
    ]
    ++ lib.mapAttrsToList (name: g: {
      assertion =
        builtins.match "[a-z][a-z0-9_-]{0,25}" name != null
        && lib.mod g.vcpus (g.sockets * g.threads) == 0
        && !lib.hasPrefix "/nix/store/" g.disk.path
        && (
          g.disk.base == null
          || (g.disk.format == "qcow2" && !(builtins.elem g.disk.base (map (v: v.disk.path) all)))
        )
        && lib.all (
          p:
          !(builtins.elem p [
            ""
            "."
            ".."
          ])
        ) (lib.tail (lib.splitString "/" g.disk.path))
        && (g.video || g.vncDisplay == null);
      message = "Invalid guest name, CPU topology, disk path or VNC without video for ${name}";
    }) guests;
    environment.systemPackages = [
      tools
      pkgs.qemu_kvm
    ];
    users.users = lib.mapAttrs' (
      name: _:
      lib.nameValuePair "qemu-${name}" {
        isSystemUser = true;
        group = "qemu-${name}";
      }
    ) guests;
    users.groups = lib.mapAttrs' (name: _: lib.nameValuePair "qemu-${name}" { }) guests;
    systemd.tmpfiles.rules = lib.mapAttrsToList (
      name: _: "d /var/lib/${stateDir}/${name} 0700 qemu-${name} qemu-${name} -"
    ) guests;
    systemd.services = lib.mapAttrs' service guests;
    services.udev.extraRules = lib.concatStringsSep "\n" (
      lib.mapAttrsToList (
        name: g:
        lib.concatMapStringsSep "\n" (d: ''
          SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", KERNEL=="${usbPort d}", ATTR{idVendor}=="${builtins.substring 0 4 d.id}", ATTR{idProduct}=="${builtins.substring 5 4 d.id}", GROUP="qemu-${name}", MODE="0660"
        '') g.usb
      ) guests
    );
  };
}
