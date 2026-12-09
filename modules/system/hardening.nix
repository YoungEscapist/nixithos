# What the units ask for in protection, and what is not given.
#
# The modules of nixpkgs lean on systemd to confine their services: sandboxes,
# system call filters, resource limits.  Most of that is done by the runtime
# (pkgs/unit-runtime, unit-sandbox, unit-seccomp, the control group of the
# unit); the rest is not, and a service that asks for it runs without it.
# That must not pass unnoticed, so the build says which units ask for what
# is not done (unitc writes the same into report.txt of the database).
#
# Done: PrivateTmp, PrivateDevices, PrivateNetwork, PrivateIPC, PrivateMounts,
# ProtectSystem, ProtectHome, ProtectKernel{Tunables,Modules,Logs}, ProtectClock,
# ProtectControlGroups, ProtectHostname, ProtectProc, ProcSubset, the path
# lists (ReadWritePaths… TemporaryFileSystem), RootDirectory, NoNewPrivileges,
# CapabilityBoundingSet, AmbientCapabilities, SystemCallFilter,
# SystemCallErrorNumber, SystemCallArchitectures, RestrictAddressFamilies,
# RestrictNamespaces, RestrictRealtime, RestrictSUIDSGID,
# MemoryDenyWriteExecute, LockPersonality, and (in the control group of a
# system service) MemoryMax, MemoryHigh, MemoryLow, MemoryMin, MemorySwapMax,
# CPUQuota, CPUWeight, TasksMax, IOWeight, AllowedCPUs, AllowedMemoryNodes.
{ config, lib, pkgs, ... }:

let
  cfg = config.nixithos.hardening;
  namespaceBroker = config.boot.kernelPackages.systemd;

  # Asked for by systemd.exec(5) and systemd.resource-control(5), and not done.
  unapplied = [
    "PrivatePIDs"
    "RemoveIPC"
    "SocketBindAllow"
    "SocketBindDeny"
    "RestrictNetworkInterfaces"
    "RestrictFileSystems"
    "ExecPaths"
    "NoExecPaths"
    "SystemCallLog"
    "MountFlags"
    "RootImage"
    "NetworkNamespacePath"
    "IPCNamespacePath"
    "SecureBits"
    "SELinuxContext"
    "AppArmorProfile"
    "SmackProcessLabel"
  ];

  # …and in a user's service, which has no control group of its own to limit
  userUnapplied = unapplied ++ [
    "IPAddressAllow"
    "IPAddressDeny"
    "DevicePolicy"
    "DeviceAllow"
    "MemoryMax"
    "MemoryHigh"
    "MemoryLow"
    "MemoryMin"
    "MemorySwapMax"
    "CPUQuota"
    "CPUWeight"
    "TasksMax"
    "IOWeight"
    "AllowedCPUs"
    "AllowedMemoryNodes"
  ];

  # A value that asks for nothing (what the default is, or what is off).
  isNoop =
    v:
    if v == null || v == false then
      true
    else if lib.isList v then
      lib.all isNoop v
    else if lib.isString v then
      lib.elem (lib.toLower (lib.trim v)) [
        ""
        "no"
        "false"
        "off"
        "0"
        "auto"
        "infinity"
        "default"
      ]
    else
      false;

  asked =
    scope: keys: services:
    lib.filterAttrs (_: opts: opts != [ ]) (
      lib.mapAttrs (
        _: svc:
        lib.optionals (svc.enable or true) (
          lib.filter (
            k: svc.serviceConfig ? ${k} && !isNoop svc.serviceConfig.${k} && !(lib.elem k cfg.ignore)
          ) keys
          ++ lib.optional (
            !(lib.elem "PrivateUsers" cfg.ignore)
            && lib.elem (svc.serviceConfig.PrivateUsers or null) (
              lib.optionals (scope == "user") [ "managed" "identity" "full" ]
              ++ lib.optional (scope == "system" && !cfg.managedUsers.enable) "managed"
            )
          ) "PrivateUsers"
        )
      ) services
    );

  system = asked "system" unapplied config.systemd.services;
  user = asked "user" userUnapplied config.systemd.user.services;

  lines =
    scope: set:
    lib.mapAttrsToList (n: opts: "  ${scope}${n}: ${lib.concatStringsSep ", " opts}") set;
in
{
  options.nixithos.hardening = {
    managedUsers.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Run the kernel-matched namespace broker for managed user namespaces.
        This feature uses the BPF LSM and requires s6.systemdPackages = "keep".
      '';
    };
    warnUnapplied = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Warn, when the system is built, about the units that ask for
        protection which the runtime does not give them (PrivatePIDs=,
        RootImage=, resource limits of a user's service,
        and the like), as one warning with the units and their settings.
        The settings of units that come from packages and not from
        `systemd.services` are not looked at here; unitc lists those in the
        `report.txt` of the unit database.
      '';
    };

    ignore = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [
        "PrivatePIDs"
        "RemoveIPC"
      ];
      description = "Settings the warning leaves out.";
    };

    unapplied = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.str);
      readOnly = true;
      internal = true;
      default = system // lib.mapAttrs' (n: v: lib.nameValuePair "user:${n}" v) user;
      description = "The settings of units that are asked for and not done; what the warning lists.";
    };
  };

  config = lib.mkMerge [
    { warnings = lib.optional (cfg.warnUnapplied && (system != { } || user != { })) ''
        Some units ask for protection that NixithOS does not give them (they run
        without it):
        ${lib.concatStringsSep "\n" (lines "" system ++ lines "user " user)}
        Set nixithos.hardening.warnUnapplied = false to silence this, or list
        settings in nixithos.hardening.ignore.
      '';
    }
    (lib.mkIf cfg.managedUsers.enable {
      assertions = [{
        assertion = config.s6.systemdPackages == "keep";
        message = ''PrivateUsers=managed requires s6.systemdPackages = "keep" for the kernel-matched namespace broker.'';
      }];
      environment.etc."nixithos/managed-user-varlink".text = "${namespaceBroker}/bin/varlinkctl\n";
      systemd.sockets.systemd-nsresourced = {
        wantedBy = [ "sockets.target" ];
        socketConfig = {
          ListenStream = "/run/systemd/io.systemd.NamespaceResource";
          FileDescriptorName = "varlink";
          SocketMode = "0600";
          RemoveOnStop = true;
        };
      };
      systemd.services.systemd-nsresourced = {
        description = "Namespace Resource Manager";
        wantedBy = [ "multi-user.target" ];
        requires = [ "systemd-nsresourced.socket" ];
        after = [ "systemd-nsresourced.socket" ];
        serviceConfig = {
          # Use the kernel's namespace lifecycle and pinned maps without
          # asking PID 1 to store FDs. Check that the broker can accept
          # requests before starting the services that depend on it.
          Type = "exec";
          Restart = "on-failure";
          TimeoutStartSec = "120s";
          ExecStartPre = "${pkgs.gnugrep}/bin/grep -Eq (^|,)bpf(,|$) /sys/kernel/security/lsm";
          ExecStart = "${namespaceBroker}/lib/systemd/systemd-nsresourced";
          ExecStartPost = "${namespaceBroker}/bin/varlinkctl --quiet --no-ask-password --timeout=105 call /run/systemd/io.systemd.NamespaceResource org.varlink.service.GetInfo {}";
          RuntimeDirectory = "systemd/nsresource";
          RuntimeDirectoryPreserve = "yes";
          RestrictAddressFamilies = [ "AF_UNIX" "AF_NETLINK" ];
          NoNewPrivileges = true;
        };
      };
    })
  ];
}
