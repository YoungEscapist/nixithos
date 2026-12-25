# Builds the system closure (`system.build.toplevel`).
#
# Option declarations come from upstream's top-level.nix (imported options-only
# in ../module-list.nix); this is the builder.  The layout matches NixOS so
# that boot loaders, bootspec and nixos-rebuild find what they expect:
#
#   init                      stage 2, run as PID 1 by the initrd
#   activate, dry-activate    activation script
#   etc, sw, kernel, initrd…  as on NixOS
#   s6                        init base directory, s6-rc database and unit data
#   systemd                   -> the shim package (for /run/current-system/systemd)
{
  config,
  lib,
  pkgs,
  ...
}:

let
  systemBuilder = ''
    mkdir $out

    cp ${config.system.build.bootStage2} $out/init
    substituteInPlace $out/init --subst-var-by systemConfig $out

    ln -s ${config.system.build.etc}/etc $out/etc
    ln -s ${config.system.path} $out/sw
    ln -s "$systemd" $out/systemd

    echo -n "${if config.nixithos.init == "s6" then "s6-rc" else config.nixithos.init} ${toString config.systemd.package.interfaceVersion}" > $out/init-interface-version
    echo -n "$nixosLabel" > $out/nixos-version
    echo -n "${config.boot.kernelPackages.stdenv.hostPlatform.system}" > $out/system

    ${config.system.systemBuilderCommands}

    printf "%s " "''${extraDependencies[@]}" > "$out/extra-dependencies"

    ${lib.optionalString (
      # (always there from nixpkgs 26.11 on, where the option is gone)
      !config.boot.isContainer && (lib.versionAtLeast lib.trivial.release "26.11" || config.boot.bootspec.enable)
    ) ''
      ${config.boot.bootspec.writer}
      ${lib.optionalString config.boot.bootspec.enableValidation ''${config.boot.bootspec.validator} "$out/${config.boot.bootspec.filename}"''}
    ''}
  '';

  baseSystem = pkgs.stdenvNoCC.mkDerivation (
    {
      name = "nixith-system-${config.system.name}-${config.system.nixos.label}";
      preferLocalBuild = true;
      allowSubstitutes = false;
      buildCommand = systemBuilder;

      systemd = config.systemd.package;

      nixosLabel = config.system.nixos.label;

      inherit (config.system) extraDependencies;
    }
    // config.system.systemBuilderArgs
    // {
      __structuredAttrs = true;
    }
  );

  baseSystemAssertWarn = lib.asserts.checkAssertWarn config.assertions config.warnings baseSystem;

  inherit (config.system.replaceDependencies) replacements cutoffPackages;

  # A check is a function from a system to a derivation whose output is empty
  # when everything is fine and says what is wrong otherwise.  The text is
  # read at evaluation time, so a failure stops `nixos-rebuild` before it
  # installs anything, with that text as the error.
  # Put both sets of checks in one build request. Nix can then scan the
  # original closure while rewriting its dependencies. The two reports
  # stay separate so the original diagnostic still takes precedence.
  verdicts = pkgs.runCommandLocal "nixith-replacement-verdicts" {
    before = map (check: check baseSystemAssertWarn) config.system.replaceDependencies.preChecks;
    after = map (check: check replaced) config.system.replaceDependencies.postChecks;
  } ''
    mkdir "$out"
    cat $before </dev/null > "$out/before"
    cat $after </dev/null > "$out/after"
  '';

  # ninit uses the native rewriter throughout. On other systems that
  # already build the Rust-based nixtui, use it for the large system profile.
  # Keep the identities of all other rewritten packages (and their caches).
  rewriteWith = narRewriter: pkgs.callPackage ../../pkgs/replace-direct-dependencies.nix {
    inherit narRewriter;
    # A system with nix.enable = false still needs nix-store in the builder.
    nix =
      if config.nix.enable then config.nix.package
      else (import pkgs.path { inherit (pkgs.stdenv.buildPlatform) system; }).nix;
  };
  nativeRewrite = rewriteWith (pkgs.buildPackages.callPackage ../../pkgs/rewrite-references.nix { });
  shellRewrite = rewriteWith null;

  # replaceDependencies already filters absent outputs using its reference
  # graph. Suppress its warnings for optional outputs (e.g. 32-bit libraries)
  # so we don't have to materialize and read a second closure just to prefilter.
  replaced =
    if replacements == [ ] then
      baseSystemAssertWarn
    else
      (pkgs.replaceDependencies.override {
        # Reuse the reference graph from the symbol check. Leave other
        # runCommandLocal calls (including deferred realisation) alone.
        runCommandLocal = name: attrs: script:
          if name == "references.nix" && attrs ? exportReferencesGraph
            && builtins.isList attrs.exportReferencesGraph
            && builtins.length attrs.exportReferencesGraph == 2
            && builtins.head attrs.exportReferencesGraph == "graph"
          then pkgs.callPackage ../../pkgs/reference-graph.nix { }
            (builtins.elemAt attrs.exportReferencesGraph 1)
          else pkgs.runCommandLocal name attrs script;
        replaceDirectDependencies = args:
          if config.nixithos.init == "ninit" ||
             (config.nixith.enable && toString args.drv == toString config.system.path)
          then nativeRewrite args
          else shellRewrite args;
      })
        {
          drv = baseSystemAssertWarn;
          inherit replacements cutoffPackages;
          verbose = false;
        };

  system =
    if replacements == [ ] then
      baseSystemAssertWarn
    else
      let
        before = builtins.readFile "${verdicts}/before";
        after = builtins.readFile "${verdicts}/after";
      in
      if before != "" then
        throw "the dependency replacement cannot be applied to this system:\n${before}"
      else if after != "" then
        throw "the system with replaced dependencies is not what was asked for:\n${after}"
      else
        replaced;

  systemWithBuildDeps = system.overrideAttrs (o: {
    systemBuildClosure = pkgs.closureInfo { rootPaths = [ system.drvPath ]; };
    buildCommand = o.buildCommand + ''
      ln -sn $systemBuildClosure $out/build-closure
    '';
  });
in

{
  options.system.replaceDependencies = {
    preChecks = lib.mkOption {
      type = lib.types.listOf lib.types.unspecified;
      default = [ ];
      internal = true;
      description = ''
        Checks (see above) run on the system as it is before the replacements
        are applied.
      '';
    };

    postChecks = lib.mkOption {
      type = lib.types.listOf lib.types.unspecified;
      default = [ ];
      internal = true;
      description = ''
        Checks run on the system after the replacements have been applied.
        This is where `system.forbiddenDependenciesRegexes` is enforced when
        there are replacements, because only then the closure that counts
        is the replaced one.
      '';
    };
  };

  config = {
    system.systemBuilderCommands = lib.optionalString (replacements == [ ] && config.system.forbiddenDependenciesRegexes != [ ]) (
      lib.concatStringsSep "\n" (
        map (regex: ''
          if [[ -n $closureInfo ]]; then
            if forbiddenPaths="$(grep -E -- ${lib.escapeShellArg regex} $closureInfo/store-paths)"; then
              echo -e "System closure $out contains the following disallowed paths:\n$forbiddenPaths"
              exit 1
            fi
          fi
        '') config.system.forbiddenDependenciesRegexes
      )
    );

    system.systemBuilderArgs = {
      # Not used by the builder; listing the checks makes them build
      # dependencies of the system without adding them to its closure.
      passedChecks = lib.concatStringsSep " " config.system.checks;
    }
    // lib.optionalAttrs (config.i18n.glibcLocales != null) {
      localeArchive = "${config.i18n.glibcLocales}/lib/locale/locale-archive";
    }
    // lib.optionalAttrs (replacements == [ ] && config.system.forbiddenDependenciesRegexes != [ ]) {
      closureInfo = pkgs.closureInfo {
        rootPaths = [
          # Overridden to avoid infinite recursion, and to let
          # extraDependencies add otherwise forbidden paths.
          (config.system.build.toplevel.overrideAttrs (_: {
            extraDependencies = [ ];
            closureInfo = null;
          }))
        ];
      };
    };

    system.build.toplevel =
      if config.system.includeBuildDependencies then systemWithBuildDeps else system;

    # The system as it is before s6.systemdPackages = "replace" does its
    # work: what to look at when a check of the replaced closure fails.
    system.build.toplevelUnreplaced = baseSystemAssertWarn;
    # ... and after, without the checks: `nix why-depends` on it shows what
    # still holds on to systemd when they fail
    system.build.toplevelReplacedUnchecked = replaced;
  };
}
