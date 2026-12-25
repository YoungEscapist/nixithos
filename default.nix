# Non-flake entry point.
#
#   nix-build -A tests.<name>                  run a VM test (boot, units, switch, login)
#   nix-build -A configs.<name>.toplevel       build one of the sample systems
#   nix-build -A configs.<name>.vm             …or a script that boots it in QEMU
#
# To evaluate your own configuration:
#
#   (import ./. { }).eval { modules = [ ./configuration.nix ]; }
{
  nixpkgs ? import ./lib/nixpkgs.nix,
  system ? builtins.currentSystem,
  # Any other string makes every test a different derivation: to run one that
  # has passed again (`--argstr salt 2`), e.g. to see whether it is flaky.
  salt ? "",
}:

let
  source = import ./lib/store-source.nix nixpkgs;
  lib = import "${source}/lib";

  eval =
    args:
    import ./lib/eval-config.nix (
      {
        nixpkgs = source;
        inherit system lib;
      }
      // args
    );

  sample =
    file:
    let
      sys = eval { modules = [ file ]; };
    in
    sys.config.system.build // { inherit (sys) config options pkgs; };

  hostPkgs = import nixpkgs { inherit system; };
  image = eval { modules = [ ./images/iso.nix ]; };

  # A function from a test (a module, or a file with one in it) to the
  # derivation that runs it.  `systemdPackages` is what the nodes do about
  # the systemd in packages, unless the test says otherwise.
  runnerFor =
    systemdPackages:
    {
      moduleMode ? false,
      init ? "s6",
    }:
    let
      testing = import ./lib/testing.nix {
        nixpkgs = source;
        inherit
          lib
          systemdPackages
          moduleMode
          init
          ;
      };
    in
    file:
    testing.runTest {
      imports = [ file ];
      inherit hostPkgs;
      defaults = lib.mkIf (salt != "") { environment.etc."test-salt".text = salt; };
    };

  # the default mode of the system: packages from the cache, two libraries
  # swapped under them
  runTest = runnerFor "replace" { };

  # ... the same, with the nodes built from nixpkgs' own list of modules and
  # modules/default.nix (`nixosModules.default`), as `nixosSystem` would
  runModule = runnerFor "replace" { moduleMode = true; };

  # ... and the other mode, which compiles the packages without systemd
  runRebuild = runnerFor "rebuild" { };

  # ... and the default mode on the other init system (nixithos.init)
  runDinit = runnerFor "replace" { init = "dinit"; };

  # ... and on the third (runit)
  runRunit = runnerFor "replace" { init = "runit"; };

  # ... and on the fourth (OpenRC)
  runOpenrc = runnerFor "replace" { init = "openrc"; };

  runFinit = runnerFor "replace" { init = "finit"; };
  runNinit = runnerFor "replace" { init = "ninit"; };

  # nixpkgs with `nixos/lib/testing-python.nix` replaced.  Every test of
  # nixos/tests/all-tests.nix goes through it: `runTest` there is its
  # `evalTest`, old-style tests (make-test-python.nix) are its `makeTest`.
  # The replacement builds the machines from this tree instead of the stock
  # module list, on binaries from the cache (s6.systemdPackages = "replace"),
  # which is what the tests are written for.  The tests themselves are
  # copies, so that their relative imports find it; all else is linked.
  upstreamTreeFor =
    init:
    let
      adapter = builtins.toFile "testing-python.nix" ''
        args@{
          system,
          pkgs ? import ../.. { inherit system; },
          minimal ? false,
          config ? { },
          specialArgs ? null,
          extraConfigurations ? [ ],
        }:
        let
          lib = pkgs.lib;
          testing = import ${toString ./lib/testing.nix} {
            nixpkgs = "${source}";
            inherit lib;
            systemdPackages = "replace";${
              lib.optionalString (init != "s6") " init = ${builtins.toJSON init};"
            }
          };
          extraTestModule = {
            config.hostPkgs = pkgs;
            ${lib.optionalString (salt != "") ''
              config.defaults.environment.etc."test-salt".text = ${builtins.toJSON salt};
            ''}
          };
          evalTest = module: testing.evalTest {
            imports = [ extraTestModule module ];
          };
        in
        rec {
          inherit pkgs evalTest;

          runTest = module: testing.runTest {
            imports = [ extraTestModule module ];
          };

          makeTest = t:
            let
              testConfig = (evalTest {
                imports = [
                  { _file = "makeTest parameters"; config = t; }
                  { defaults = { imports = extraConfigurations; }; }
                ];
              }).config;
            in
            testConfig.test // testConfig;

          simpleTest = as: (makeTest as).test;
        }
      '';
    in
    hostPkgs.runCommand "nixpkgs-for-tests${lib.optionalString (init != "s6") "-${init}"}" {
      preferLocalBuild = true;
    } ''
      mkdir -p $out/nixos/lib
      for f in ${source}/*; do
        n=$(basename "$f")
        [ "$n" = nixos ] || ln -s "$f" "$out/$n"
      done
      for f in ${source}/nixos/*; do
        n=$(basename "$f")
        case $n in tests|lib) ;; *) ln -s "$f" "$out/nixos/$n" ;; esac
      done
      for f in ${source}/nixos/lib/*; do
        ln -s "$f" "$out/nixos/lib/$(basename "$f")"
      done
      rm $out/nixos/lib/testing-python.nix
      cp ${adapter} $out/nixos/lib/testing-python.nix
      cp -r ${source}/nixos/tests $out/nixos/tests
      chmod -R u+w $out/nixos/tests
    '';

  # nixpkgs' tests (all-tests.nix, with the arguments it gives each) on that
  # tree for one init system
  upstreamFor =
    attr: init:
    let
      all = import "${upstreamTreeFor init}/nixos/tests/all-tests.nix" {
        inherit system;
        pkgs = hostPkgs;
        callTest = config: config.test;
      };
      ours =
        path: t:
        if lib.isDerivation t && !(t.nixithos or false) then
          throw "${attr}.${lib.concatStringsSep "." path} is not built through this tree"
        else
          t;
    in
    lib.mapAttrsRecursiveCond (t: !lib.isDerivation t) ours all;

in
{
  inherit eval nixpkgs lib;
  # Bootstrap updates on systems installed before nixith update was available.
  nixith = (eval { modules = [ ]; }).config.system.build.nixith;
  verified = import ./pkgs/nixith-verified { pkgs = hostPkgs; };

  # Use the same package selection and offline index as the installed profile.
  cybersecurity =
    let
      ids = builtins.attrNames (import ./profiles/cybersecurity/catalog.nix);
    in lib.genAttrs ([ "all" ] ++ ids) (name: hostPkgs.mkShellNoCC {
      name = "cybersecurity-${name}";
      packages = import ./profiles/cybersecurity/packages.nix hostPkgs
        (if name == "all" then ids else [ name ]);
    });

  # A separate, strict target userland. Build tools stay on the Nix host.
  musl = import ./musl {
    inherit nixpkgs system;
    configuration = import ./examples/musl-minimal.nix;
  };

  # The test suite: all of these pass.
  tests = lib.mapAttrs (_: runTest) {
    boot = ./tests/boot.nix;
    boot-splash = ./tests/boot-splash.nix;
    units = ./tests/units.nix;
    switch = ./tests/switch.nix;
    desktop-switch = ./tests/desktop-switch.nix;
    login = ./tests/login.nix;
    # what the default mode does to the closure
    replace = ./tests/replace.nix;
    elogind = ./tests/elogind.nix;
    user-services = ./tests/user-services.nix;
    sandbox = ./tests/sandbox.nix;
    hardening = ./tests/hardening.nix;
    unit-policies = ./tests/unit-policies.nix;
    managed-userns = ./tests/managed-userns.nix;
    containers = ./tests/containers.nix;
    snapshots = ./tests/snapshots.nix;
    installer-disk = ./tests/installer-disk.nix;
    installer-previews = ./tests/installer-previews.nix;
    installer-swap = ./tests/installer-swap.nix;
    cybersecurity = ./tests/cybersecurity.nix;
    timesync = ./tests/timesync.nix;
    # an installed system: GRUB (BIOS) and Limine (UEFI) start s6 and reboot
    bootloader = ./tests/bootloader.nix;
    # an installed system goes from one init system to another and back
    init-change = ./tests/init-change.nix;
    # a generation that does not boot is gone from the boot loader's default
    rollback-systemd-boot = ./tests/rollback-systemd-boot.nix;
    rollback-grub = ./tests/rollback-grub.nix;
    rollback-limine = ./tests/rollback-limine.nix;
  }
  // {
    rebuild-inputs = import ./tests/rebuild-inputs.nix { inherit eval; };
    replacement-checks = import ./tests/replacement-checks.nix { inherit eval; };
    unit-links = import ./tests/unit-links.nix { pkgs = hostPkgs; };
    s6-rescan = import ./tests/s6-rescan.nix { inherit nixpkgs system; };
    s6-status = import ./tests/s6-status.nix { inherit nixpkgs system; };
    listing = import ./tests/listing.nix { inherit nixpkgs system; };
    ninit-listing = import ./tests/ninit-listing.nix { inherit nixpkgs system; };
    notify-ready = import ./tests/notify-ready.nix { inherit nixpkgs system; };
    finit-settle = import ./tests/finit-settle.nix { pkgs = hostPkgs; };
    signed-channel = import ./tests/signed-channel.nix { pkgs = hostPkgs; };
    update = import ./tests/update.nix { pkgs = hostPkgs; };
    # the same boot and units, with the nodes built from nixpkgs' unmodified
    # module list plus `nixosModules.default`
    installer-musl = import ./tests/installer-musl.nix { pkgs = hostPkgs; };
    installer-ui = import ./tests/installer-ui.nix {
      pkgs = hostPkgs;
      installer = image.config.system.build.nixithInstaller;
    };
    module = runModule ./tests/boot.nix;
    module-units = runModule ./tests/units.nix;
    # s6.systemdPackages = "rebuild": the same boot, with the packages compiled
    # without systemd (hours on a desktop, so not part of a quick run)
    rebuild = runRebuild ./tests/boot.nix;
  } // lib.optionalAttrs (system == "x86_64-linux") {
    preview = import ./tests/preview.nix { inherit eval hostPkgs; };
    verified-units = runTest ./tests/verified-units.nix;
    musl = (import ./tests/musl.nix { inherit nixpkgs system; }).test;
    musl-disk = (import ./tests/musl.nix { inherit nixpkgs system; }).diskTest;
  };

  # The same tests with dinit as init (nixithos.init = "dinit"):
  #
  #   nix-build -A dinit.boot
  ninit = lib.mapAttrs (_: runNinit) {
    boot = ./tests/boot.nix;
    units = ./tests/units.nix;
    unit-policies = ./tests/unit-policies.nix;
    switch = ./tests/switch.nix;
    desktop-switch = ./tests/desktop-switch.nix;
    journal = ./tests/ninit-journal.nix;
    login = ./tests/login.nix;
    sandbox = ./tests/sandbox.nix;
    user-services = ./tests/user-services.nix;
    replace = ./tests/replace.nix;
  };

  finit = lib.mapAttrs (_: runFinit) {
    smoke = ./tests/finit.nix;
    control = ./tests/finit-control.nix;
    boot = ./tests/boot.nix;
    units = ./tests/units.nix;
    switch = ./tests/switch.nix;
    login = ./tests/login.nix;
    elogind = ./tests/elogind.nix;
    user-services = ./tests/user-services.nix;
    sandbox = ./tests/sandbox.nix;
    hardening = ./tests/hardening.nix;
    unit-policies = ./tests/unit-policies.nix;
    timesync = ./tests/timesync.nix;
    rollback-systemd-boot = ./tests/rollback-systemd-boot.nix;
    rollback-grub = ./tests/rollback-grub.nix;
    rollback-limine = ./tests/rollback-limine.nix;
  };

  dinit = lib.mapAttrs (_: runDinit) {
    boot = ./tests/boot.nix;
    units = ./tests/units.nix;
    switch = ./tests/switch.nix;
    desktop-switch = ./tests/desktop-switch.nix;
    login = ./tests/login.nix;
    elogind = ./tests/elogind.nix;
    user-services = ./tests/user-services.nix;
    sandbox = ./tests/sandbox.nix;
    hardening = ./tests/hardening.nix;
    unit-policies = ./tests/unit-policies.nix;
    managed-userns = ./tests/managed-userns.nix;
    containers = ./tests/containers.nix;
    timesync = ./tests/timesync.nix;
    rollback-systemd-boot = ./tests/rollback-systemd-boot.nix;
    rollback-grub = ./tests/rollback-grub.nix;
    rollback-limine = ./tests/rollback-limine.nix;
  } // lib.optionalAttrs (system == "x86_64-linux") {
    verified-units = runDinit ./tests/verified-units.nix;
  };

  # ... and with runit (nixithos.init = "runit"):
  #
  #   nix-build -A runit.boot
  runit = lib.mapAttrs (_: runRunit) {
    boot = ./tests/boot.nix;
    units = ./tests/units.nix;
    switch = ./tests/switch.nix;
    login = ./tests/login.nix;
    elogind = ./tests/elogind.nix;
    user-services = ./tests/user-services.nix;
    sandbox = ./tests/sandbox.nix;
    timesync = ./tests/timesync.nix;
  };

  # ... and with OpenRC (nixithos.init = "openrc"):
  #
  #   nix-build -A openrc.boot
  openrc = lib.mapAttrs (_: runOpenrc) {
    boot = ./tests/boot.nix;
    units = ./tests/units.nix;
    switch = ./tests/switch.nix;
    login = ./tests/login.nix;
    elogind = ./tests/elogind.nix;
    user-services = ./tests/user-services.nix;
    sandbox = ./tests/sandbox.nix;
    timesync = ./tests/timesync.nix;
  };

  # A scratch test for poking at a VM; not part of the suite.
  wip = lib.mapAttrs (_: runTest) {
    debug = ./tests/debug.nix;
  };

  # nixpkgs' own NixOS tests, as `nixosTests` has them (all-tests.nix, with
  # the arguments it gives each), run against this tree (see upstreamTree):
  #
  #   nix-build -A upstream.openssh
  #   nix-build -A upstream.postgresql.postgresql   (a group of tests)
  #   nix-build -A upstream.networking.scripted.static
  #
  # The few entries there that do not come through testing-python.nix (a
  # package's own tests, checks of an evaluated configuration) would test
  # stock NixOS; they are refused.  Most of the tests assume systemd in
  # places; what they find is what is left to do.
  upstream = upstreamFor "upstream" "s6";

  # …and the same tests with dinit as init (nixithos.init = "dinit"):
  #
  #   nix-build -A upstreamDinit.openssh
  upstreamDinit = upstreamFor "upstreamDinit" "dinit";

  # All of the above on the other nixpkgs the tree is tested with, the
  # revision of nixos-unstable in lib/nixpkgs-unstable.json (what `nixith
  # channel unstable` and the installer's "unstable" release build from):
  #
  #   nix-build -A unstable.tests.boot
  unstable = import ./. {
    nixpkgs = import ./lib/pin.nix ./lib/nixpkgs-unstable.json;
    inherit system salt;
  };

  # the installation/live ISO (images/iso.nix)
  iso = image.config.system.build.isoImage;
  cybersecurity-iso = (eval { modules = [ ./images/cybersecurity.nix ]; }).config.system.build.isoImage;
  graphical = (eval { modules = [ ./images/graphical.nix ]; }).config.system.build.isoImage;
  installer = image.config.system.build.nixithInstaller;

  configs = lib.mapAttrs (_: sample) {
    minimal = ./tests/configs/minimal.nix;
    vm = ./tests/configs/vm.nix;
    cached = ./tests/configs/cached.nix;
    replaced = ./tests/configs/replaced.nix;
    desktops = ./tests/configs/desktops.nix;
  };
}
