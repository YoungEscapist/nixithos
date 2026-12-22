{ config, lib, pkgs, ... }:
let
  initCfg = config.s6.init;
  db = config.system.build.s6Database;
  package = pkgs.callPackage ../../pkgs/ninit { };
  limits = import ../init-limits.nix { inherit lib; } initCfg.limits;
  env = [ "PATH=${pkgs.nixithos.unitTools}/bin:${initCfg.path}" ]
    ++ lib.mapAttrsToList (n: v: "${n}=${v}") initCfg.environment;
  final = pkgs.writeShellScript "ninit-final" ''
    [ "$PPID" = 1 ] && [ "$(< /proc/1/comm)" = ninit ] || exit 100
    export PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.util-linux ]}
    trap "" TERM INT HUP
    kill -TERM -1 2>/dev/null || true
    sleep 1
    ${initCfg.finalCommands}
    sync
    swapoff -a 2>/dev/null
    while read -r _ mp _; do
      case "$mp" in
        / | /proc | /proc/* | /sys | /sys/* | /dev | /dev/* | /run | /run/* | /nix | /nix/store) continue ;;
      esac
      umount -- "$mp" 2>/dev/null || mount -o remount,ro -- "$mp" 2>/dev/null
    done < <(tac /proc/mounts)
    sync
    mount -o remount,ro / 2>/dev/null
  '';
  init = pkgs.writeScriptBin "init" ''
    #!${pkgs.runtimeShell}
    [ "$$" = 1 ] || exit 100
    export PATH=${lib.makeBinPath [ pkgs.coreutils ]}
    ${limits}
    mkdir -p /run/units /run/uncaught-logs
    ln -sfn ${db} /run/units/.db
    ln -sfn ${db} /nix/var/nix/gcroots/units-live 2>/dev/null
    : >/run/units/.booting
    exec env -i ${lib.escapeShellArgs env} ${package}/bin/ninit ${final}
  '';
in {
  options.nixithos.sharedJournal = lib.mkEnableOption ''
    the experimental single-process Rust journal with ninit. It writes UTC
    timestamps, keeps ten 1 MB archives per service and replaces console forwarding
  '';
  config = lib.mkIf (config.nixithos.init == "ninit") {
    system.build.ninitInit = init;
    assertions = [ {
      assertion = !config.nixithos.sharedJournal || config.s6.logging.script == "n10 s1000000 T";
      message = "ninit-journal only supports the default s6.logging.script";
    } ];
    s6.rc.services.ninit-journal = lib.mkIf config.nixithos.sharedJournal {
      type = "longrun";
      notificationFd = 3;
      run = ''
        #!${pkgs.runtimeShell}
        exec ${package}/bin/ninit --journal ${lib.escapeShellArg config.s6.logging.directory}
      '';
    };
    environment.systemPackages = [ package ];
    nixithos.verifiedRestart = lib.mkDefault true;
    s6.logging.nativeLauncher = lib.mkDefault true;
  };
}
