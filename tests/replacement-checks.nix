# Exercise the real before/after checks on small closures. No invalid
# system is activated.
{ eval }:
let
  node = eval {
    modules = [ {
      s6.systemdPackages = "replace";
      # Splitting the second expression at the space would reject clean.
      system.forbiddenDependenciesRegexes = [
        "-nixith-forbidden-fixture$"
        "-nixith-allowed-fixture with spaces"
      ];
    } ];
  };
  inherit (node) pkgs;
  inherit (node.config.system.replaceDependencies) preChecks postChecks;
  # The link succeeds against our test stub. The NixithOS shim lacks the
  # symbol, which must be diagnosed even when the file name contains spaces.
  fixture = pkgs.runCommandCC "nixith-broken-consumer" { } ''
    mkdir "$out"
    echo 'int sd_nixith_missing(void) { return 1; }' > stub.c
    echo 'extern int sd_nixith_missing(void); int probe(void) { return sd_nixith_missing(); }' > probe.c
    $CC -fPIC -shared stub.c -Wl,-soname,libsystemd.so.0 -o libsystemd.so.0
    $CC -fPIC -shared probe.c ./libsystemd.so.0 -o "$out/probe with spaces.so"
    echo 'int udev_nixith_missing(void) { return 1; }' > other.c
    echo 'extern int udev_nixith_missing(void); int probe(void) { return udev_nixith_missing(); }' > other-probe.c
    $CC -fPIC -shared other.c -Wl,-soname,libudev.so.1 -o libudev.so.1
    $CC -fPIC -shared other-probe.c ./libudev.so.1 -o "$out/probe | &.so"
    echo '#!/bin/sh' > "$out/script"
    chmod +x "$out/script"
  '';
  # Cover paths in text, a shared suffix in a binary, UTF-16LE paths and
  # self references. The replacement names deliberately differ.
  old = pkgs.writeText "old.pkg" "old";
  new = pkgs.writeText "new.pkg" "new";
  hash = path: builtins.substring 0 32 (baseNameOf path);
  sample = pkgs.runCommand "nixith-rewrite-fixture" { } ''
    mkdir "$out"
    ln -s "${old}" "$out/link"
    printf '%s' "$out" > "$out/self"
    printf 'prefix\0%s\0suffix' "${old}-extra" > "$out/raw"
    printf '%s' "${old}" | sed 's/./&\x00/g' > "$out/wide"
    printf '%s' "${hash old}" | sed 's/./&\x00/g' > "$out/wide-hash"
    printf '%s' "${old}" | sed 's/old[.]pkg/oldXpkg/' > "$out/partial"
  '';
  rewrite = args: pkgs.callPackage ../pkgs/replace-direct-dependencies.nix args {
    drv = sample;
    replacements = [ { oldDependency = old; newDependency = new; } ];
  };
  rewritten = rewrite { };
  native = rewrite {
    narRewriter = pkgs.buildPackages.callPackage ../pkgs/rewrite-references.nix { };
  };
  forbidden = pkgs.writeText "nixith-forbidden-fixture" "forbidden";
  indirect = pkgs.writeText "nixith-transitive-reference" (toString forbidden);
  clean = pkgs.writeText "nixith-allowed-fixture" "allowed";
  verdict = checks: root: map (check: check root) checks;
in
pkgs.runCommand "nixith-replacement-checks" {
  before = verdict preChecks fixture;
  after = verdict postChecks indirect;
  allowed = verdict (preChecks ++ postChecks) clean;
} ''
  grep -F 'probe with spaces.so: sd_nixith_missing' $before
  grep -F 'probe | &.so: udev_nixith_missing' $before
  grep -F '${forbidden}' $after
  for result in $allowed; do test ! -s "$result"; done
  for result in ${rewritten} ${native}; do
    test "$(readlink $result/link)" = "${new}"
    test "$(cat $result/self)" = "$result"
    printf 'prefix\0%s\0suffix' "${new}-extra" | cmp - $result/raw
    printf '%s' "${new}" | sed 's/./&\x00/g' | cmp - $result/wide
    printf '%s' "${hash new}" | sed 's/./&\x00/g' | cmp - $result/wide-hash
    printf '%s' "${new}" | sed 's/new[.]pkg/oldXpkg/' | cmp - $result/partial
  done
  touch "$out"
''
