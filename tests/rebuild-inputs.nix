# Synthetic profiles only. Check both the selected links and the Nix inputs
# that will determine whether a later generation can reuse service builders.
{ eval }:
let
  inherit (eval { modules = [ ]; }) pkgs;
  inherit (pkgs) lib;
  translations = name: text: pkgs.writeTextDir "share/locale/ru/LC_MESSAGES/${name}.mo" text;
  first = lib.lowPrio (translations "choice" "low");
  second = lib.hiPrio (translations "choice" "high");
  propagated = translations "other" "from another package";
  parent = pkgs.writeTextDir "nix-support/propagated-user-env-packages" "${propagated}\n";
  data = text: pkgs.runCommand "desktop-inputs" { } ''
    mkdir -p "$out"/{share/{dbus-1/services,polkit-1,accountsservice,systemd/user},lib/systemd/user}
    echo ${lib.escapeShellArg text} > "$out/share/dbus-1/services/org.example.service"
    touch "$out/share/polkit-1/policy" "$out/share/accountsservice/template"
    touch "$out/share/systemd/user/first.service" "$out/lib/systemd/user/second.service"
  '';
  env = { cli ? "one", service ? "one", postBuild ? "", extra ? [ ] }:
    pkgs.buildEnv {
      name = "fixture-profile";
      paths = [
        first parent second
        (pkgs.writeShellScriptBin "test-cli" "echo ${cli}")
        (data service)
      ];
      pathsToLink = [
        "/bin" "/lib" "/share" "/share/dbus-1" "/share/systemd" "/lib/systemd"
        "/share/accountsservice" "/share/polkit-1"
      ] ++ extra;
      ignoreCollisions = true;
      inherit postBuild;
    };
  profile = opts: mode: (eval {
    modules = [ {
      s6.systemdPackages = mode;
      system.path = lib.mkForce (env opts);
      nixithos.desktop.displayManager = "none";
    } ];
  }).config.system;
  base = profile { } "replace";
  cli = profile { cli = "two"; } "replace";
  changed = profile { service = "two"; } "replace";
  generated = profile {
    postBuild = ''echo custom > "$out/share/dbus-1/generated"'';
  } "replace";
  ordinary = profile { } "keep";
  explicit = { extra = [ "/share/locale" ]; };
  view = s: s.build.serviceProfile;
in
assert toString base.path != toString cli.path;
assert toString (view base) == toString (view cli);
assert toString (view base) != toString (view changed);
assert toString (view generated) == toString generated.path;
assert toString (view ordinary) == toString (env { });
assert toString (profile explicit "replace").path == toString (env explicit);
pkgs.runCommand "nixith-rebuild-inputs" {
  before = base.path;
  after = cli.path;
  reference = ordinary.path;
  services = view base;
  updated = view changed;
} ''
  test "$("$before/bin/test-cli")" = one
  test "$("$after/bin/test-cli")" = two
  test -L "$before/share/locale"
  test "$(readlink "$before/share/locale")" = "$(readlink "$after/share/locale")"
  diff -r --no-dereference "$reference/share/locale/" "$before/share/locale/"
  grep -qx high "$after/share/locale/ru/LC_MESSAGES/choice.mo"
  grep -qx 'from another package' "$after/share/locale/ru/LC_MESSAGES/other.mo"
  test ! -e "$services/bin/test-cli"
  grep -qx one "$services/share/dbus-1/services/org.example.service"
  grep -qx two "$updated/share/dbus-1/services/org.example.service"
  test -f "$services/share/polkit-1/policy"
  test -f "$services/share/accountsservice/template"
  test -f "$services/share/systemd/user/first.service"
  test -f "$services/lib/systemd/user/second.service"
  touch "$out"
''
