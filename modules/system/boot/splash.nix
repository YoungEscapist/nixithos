# A local console animation shared by all init backends. /run and /dev
# move into stage 2, so the renderer can stay up through switch_root.
{ config, lib, pkgs, ... }:

let
  cfg = config.nixithos.bootSplash;
  splash = lib.getExe (pkgs.callPackage ../../../pkgs/nixith-splash { });
  encrypted = config.boot.initrd.luks.devices != { };
  start = cmd: ''
    case " $(cat /proc/cmdline) " in
      *" nosplash "*|*" boot.debug"*|*" debug1"*|*" boot.trace "*|*" debugtrace "*|*" single "*|*" rescue "*|*" emergency "*) ;;
      *)
        if (umask 077; : > /run/nixith-splash); then
          ${cmd} show </dev/null >/dev/null 2>&1 8>&- 9>&- &
          bootSplashPid=$!
        fi
        ;;
    esac
  '';
in
{
  options.nixithos.bootSplash.enable = lib.mkEnableOption ''
    the animated NixithOS snowflake on tty1 during boot. Press Escape for
    the text console or append `nosplash` to the kernel command line
  '';

  config = lib.mkIf (cfg.enable && !config.boot.isContainer) {
    # Resolve the handoff through the booted generation. Changing the art
    # should not cause the runtime and every compiled unit to be rebuilt.
    system.systemBuilderCommands = ''
      ln -s ${splash} $out/boot-splash
    '';
    boot.consoleLogLevel = lib.mkDefault 3;
    # With quiet and EFI, deferred fbcon takeover can leave writes to
    # /dev/fb0 invisible until the very first text output at login.
    boot.kernelParams = [ "quiet" "udev.log_level=3" "fbcon=nodefer" ];
    boot.initrd = lib.mkIf config.boot.initrd.enable {
      verbose = lib.mkDefault false;
      extraUtilsCommands = ''
        copy_bin_and_libs ${splash}
      '';
      # The LUKS password prompt must be visible and have the keyboard.
      preDeviceCommands = lib.mkIf (!encrypted) (lib.mkAfter (start "nixith-splash"));
      postMountCommands = lib.mkIf encrypted (lib.mkAfter (start "nixith-splash"));
    };
    boot.postBootCommands = lib.mkIf (!config.boot.initrd.enable) (start splash);
  };
}
