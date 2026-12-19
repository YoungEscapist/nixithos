{ pkgs ? import <nixpkgs> { } }:
let
  inherit (import ./toolchain.nix { inherit pkgs; }) source compiler;
  env = { tree = source; inherit compiler; };
  logic = pkgs.runCommand "nixith-rattle-logic" env ''
    mkdir "$out"
    cache=$out
    source ${./logic.sh}
  '';
  proof = pkgs.runCommand "nixith-policy.theorem" (env // {
    cache = logic;
    helper = ./logic.sh;
    policy = ./src/policy.rt;
    proofs = ./proofs;
  }) "bash ${./prove.sh}";
  engine = pkgs.runCommandCC "nixith-policy" (env // {
    inherit proof;
    sources = ./src;
  }) "bash ${./build.sh}";
  # Keep the compiler, stdio adapter and Python out of the service runtime.
  restartTable = pkgs.runCommand "nixith-restart-table" { } ''
    ${pkgs.python3.interpreter} ${./restart-table.py} ${engine} "$out"
  '';
  switchScript = ../switch-to-configuration/switch-to-configuration.sh;
  # Run only the plan path. Never execute the candidate generation's scripts.
  planScript = pkgs.writeText "nixith-plan.sh" (
    builtins.replaceStrings [ "@path@" ] [ "/run/current-system/sw/bin" ] (builtins.readFile switchScript)
  );
  facts = pkgs.writeShellScript "nixith-plan-facts" ''
    set -eu
    export PATH=${pkgs.lib.makeBinPath [ pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.diffutils ]}:/run/current-system/sw/bin
    TOPLEVEL=$(realpath -e -- "''${1:-/run/current-system}")
    export TOPLEVEL
    [[ $TOPLEVEL == /nix/store/* && -r "$TOPLEVEL/s6-db/switch.tsv" ]] || { echo "missing service database" >&2; exit 1; }
    exec ${pkgs.bash}/bin/bash ${planScript} plan --facts
  '';
  audit = pkgs.replaceVars ./audit.py { inherit engine; };
  tests = pkgs.runCommand "nixith-verified-tests" {
    inherit switchScript restartTable;
    bootScript = ../boot-assess/boot-assess.sh;
    snapshotScript = ../snapshots/snapshots.sh;
    unitc = ../unitc/unitc.py;
    runtimeScript = ../unit-runtime/unit-runtime.sh;
    installerScript = ../nixith-installer/install.sh;
    nativeBuildInputs = [ pkgs.python3 pkgs.rustc pkgs.stdenv.cc ];
  } ''
    cp ${../nixith-installer/src/plan.rs} plan.rs
    cp ${../nixtui/src/navigation.rs} navigation.rs
    cp ${./tests/predicates.rs} predicates.rs
    rustc --edition 2024 predicates.rs
    cp ${audit} audit.py
    PYTHONPATH=$PWD python3 -B ${./tests/check.py}
    touch "$out"
  '';
in
assert pkgs.stdenv.hostPlatform.system == "x86_64-linux";
pkgs.runCommand "nixith-verified" {
  passthru = { inherit engine proof tests restartTable; };
  meta = {
    description = "Read-only Rattle policy checks for NixithOS";
    mainProgram = "nixith-verified";
    platforms = [ "x86_64-linux" ];
  };
} ''
  test -e ${tests}
  mkdir -p "$out/bin"
  ln -s ${facts} "$out/bin/nixith-plan-facts"
  {
    echo '#!${pkgs.python3.interpreter} -I'
    cat ${audit}
  } > "$out/bin/nixith-verified"
  chmod +x "$out/bin/nixith-verified"
''
