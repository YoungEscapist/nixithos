# The `systemd.*` unit options, without systemd.
#
# Upstream declares these options in nixos/modules/system/boot/systemd.nix; we
# import that file for its declarations only (see ../module-list.nix) and
# provide the implementation here.  Unit text is generated exactly as upstream
# does it, with the same library code, so that every NixOS module that defines
# a service keeps working unchanged.  What differs is the consumer: instead of
# being linked into /etc/systemd/system for systemd to load, the unit
# directory is handed to the unit compiler, which turns it into an s6-rc
# service database at build time.
{
  config,
  lib,
  pkgs,
  utils,
  ...
}:

let
  cfg = config.systemd;

  inherit (utils.systemdUtils.lib)
    generateUnits
    targetToUnit
    serviceToUnit
    socketToUnit
    timerToUnit
    pathToUnit
    mountToUnit
    automountToUnit
    sliceToUnit
    ;

  enabledUnits = removeAttrs cfg.units cfg.suppressedSystemUnits;

  # Adding a CLI package changes system.path. The upstream polkit unit
  # uses that entire path as a restart trigger and AccountsService embeds
  # it in XDG_DATA_DIRS. Stopping either in a live desktop session can
  # leave clients waiting for D-Bus activation while we switch databases.
  # Narrow just those defaults at build time, before unitc hashes them.
  profile = config.system.build.serviceProfile;

  # Substitute only the two exact upstream defaults, before serviceToUnit
  # serialises them. Custom triggers and environments keep their meanings.
  profileService = name: def:
    if name == "polkit" && (def.unitConfig.X-Restart-Triggers or null)
      == "${pkgs.writeText "X-Restart-Triggers-polkit" "${config.system.path}"}"
    then def // {
      unitConfig = def.unitConfig // {
        X-Restart-Triggers = "${pkgs.writeText "X-Restart-Triggers-polkit" "${profile}"}";
      };
    }
    else if name == "accounts-daemon" && (def.environment.XDG_DATA_DIRS or null)
      == "${config.system.path}/share"
    then def // {
      environment = def.environment // { XDG_DATA_DIRS = "${profile}/share"; };
    }
    else def;
  profileUnit = name: unit:
    let
      dataDir = {
        "polkit.service" = "polkit-1";
        "accounts-daemon.service" = "accountsservice";
      }.${name} or null;
    in
    if dataDir == null || !unit.enable then unit else unit // {
      unit = pkgs.runCommand "unit-${name}" {
        original = unit.unit;
        inherit profile;
        preferLocalBuild = true;
        allowSubstitutes = false;
      } ''
        set -o pipefail
        mkdir "$out"
        file="$out/${name}"
        cp --no-preserve=mode "$original/${name}" "$file"

        # A profile consists of symlinks into the immutable store and
        # occasionally generated files. Include both, in a stable order.
        data="share/${dataDir}"
        digest=absent
        if [[ -e "$profile/$data" || -L "$profile/$data" ]]; then
          digest=$(tar -C "$profile" --sort=name --format=gnu --owner=0 --group=0 \
            --mtime=@1 -cf - "$data" | sha256sum | cut -d' ' -f1)
        fi
        ${if name == "polkit.service" then ''
          # Keep additional or custom triggers and the separate rules
          # reload trigger. Only replace the stock, path-only trigger.
          trigger=$(sed -n 's/^X-Restart-Triggers=//p' "$file")
          if [[ $trigger == ${builtins.storeDir}/*-X-Restart-Triggers-polkit &&
                -f $trigger && $(< "$trigger") == "$profile" ]]; then
            sed -i "s/^X-Restart-Triggers=.*/X-Restart-Triggers=polkit-1-$digest/" "$file"
          fi
        '' else ''
          # A running daemon must not keep referring to a GC'd generation.
          envLine="Environment=\"XDG_DATA_DIRS=$profile/share\""
          if grep -Fqx "$envLine" "$file" && grep -Fqx '[Unit]' "$file"; then
            substituteInPlace "$file" --replace-fail "$envLine" \
              'Environment="XDG_DATA_DIRS=/run/current-system/sw/share"'
            sed -i "/^\[Unit\]$/a X-AccountsService-Data=$digest" "$file"
          fi
        ''}
      '';
    };

  # the package as nixpkgs has it, whatever s6.systemdPackages did to `pkgs`:
  # systemd-boot's installer and `systemd-analyze security` are taken out of
  # it (see boot-tool.nix, client-tools.nix)
  realSystemd =
    (import pkgs.path {
      inherit (pkgs.stdenv.hostPlatform) system;
      inherit (pkgs) config;
    }).systemd;
  hasContainers = config.boot.enableContainers && config.containers != { };
  instanceCleanup = scope: {
    description = "Stop runtime service instances on shutdown";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.coreutils}/bin/true";
      ExecStop = "${config.systemd.package}/bin/systemctl ${scope} stop-runtime-instances";
    };
  };
in

{
  config = {
    assertions = lib.optional hasContainers {
      assertion = config.s6.systemdPackages == "keep";
      message = ''
        Declarative NixOS containers require s6.systemdPackages = "keep" so
        their guest systemd closure and the nspawn launcher are retained.
      '';
    };
    systemd.services.unit-instance-cleanup = instanceCleanup "" // {
      wantedBy = [ "multi-user.target" ];
      after = [ "basic.target" ];
    };
    systemd.user.services.unit-instance-cleanup = instanceCleanup "--user" // {
      wantedBy = [ "default.target" ];
    };
    # The stand-in package; its tools run units through the same runtime as
    # the system's services.
    systemd.package = lib.mkDefault (
      pkgs.nixithos.systemdShim.override {
        nixithos = pkgs.nixithos // {
          unitRuntime = config.system.build.unitRuntime;
        };
        elogind = if config.services.elogind.enable then config.services.elogind.package else null;
        inherit (config.nixithos) init;
        zramSwap = config.zramSwap.enable && !config.boot.isContainer;
        # The shim appears in each service's PATH. A change to the template
        # compiler alone must not change the environment of every service.
        instanceCompiler = "/run/current-system/s6-db/bin/unitc";
        # The boot loader is not the init system: systemd-boot's installer and
        # EFI programs come out of systemd's package as they are, with only
        # the path they refer to themselves by changed (see boot-tool.nix).
        bootTool =
          if config.boot.loader.systemd-boot.enable or false then
            pkgs.nixithos.systemdBootTool.override { systemd = realSystemd; }
          else
            null;
        # `busctl`, and `systemd-analyze security` (systemd's own scoring of a
        # unit file): client programs, out of the package as they are
        clientTools = pkgs.nixithos.systemdClientTools.override { systemd = realSystemd; };
        containerTool = if hasContainers then realSystemd else null;
      }
    );

    system.build.units = cfg.units;

    systemd.units =
      let
        withName = cfgToUnit: cfg: lib.nameValuePair cfg.name (cfgToUnit cfg);
      in
      lib.mapAttrs' (_: withName pathToUnit) cfg.paths
      // lib.mapAttrs' (name: withName (s: serviceToUnit (profileService name s))) cfg.services
      // lib.mapAttrs' (_: withName sliceToUnit) cfg.slices
      // lib.mapAttrs' (_: withName socketToUnit) cfg.sockets
      // lib.mapAttrs' (_: withName targetToUnit) cfg.targets
      // lib.mapAttrs' (_: withName timerToUnit) cfg.timers
      // lib.listToAttrs (map (withName mountToUnit) cfg.mounts)
      // lib.listToAttrs (map (withName automountToUnit) cfg.automounts);

    # Generate timer units for all services that have a ‘startAt’ value.
    systemd.timers = lib.mapAttrs (name: service: {
      wantedBy = [ "timers.target" ];
      timerConfig.OnCalendar = service.startAt;
    }) (lib.filterAttrs (name: service: service.enable && service.startAt != [ ]) cfg.services);

    # The complete unit directory: units defined through the module system,
    # units shipped by `systemd.packages`, drop-ins, aliases and the
    # .wants/.requires links.  Nothing is copied from a systemd package.
    system.build.systemUnits = (generateUnits {
      type = "system";
      units = lib.mapAttrs profileUnit enabledUnits;
      upstreamUnits = [ ];
      upstreamWants = [ ];
    }).overrideAttrs (old: {
      buildCommand = builtins.readFile ./unit-links.sh + old.buildCommand;
    });

    # Where NixOS has them.  Nothing here reads them (the compiled database
    # has what is needed); they are for people, `systemctl cat`, and tests
    # and tools that look at what a unit was generated as.
    environment.etc."systemd/system".source = config.system.build.systemUnits;
  };
}
