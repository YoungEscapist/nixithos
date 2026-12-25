# A system profile is a buildEnv. Its store path changes even for a single
# new CLI. Keep the *actual* selected links (priorities, collisions, propagated
# packages and extraSetup have all run) in a smaller input for service builders.
{ config, lib, pkgs, ... }:
let
  profile = config.system.path;
  manifest = pkgs.runCommandLocal "nixith-service-links" { inherit profile; } ''
    set -eo pipefail
    export LC_ALL=C
    : > entries
    for d in etc/dbus-1 share/dbus-1 share/polkit-1 share/accountsservice \
             lib/systemd/user share/systemd/user; do
      if [[ -e $profile/$d || -L $profile/$d ]]; then
        (cd "$profile"; find "$d" -printf '%y\0%p\0%l\0') >> entries
      fi
    done
    ${lib.optionalString (config.nixithos.desktop.displayManager != "none") ''
      # The session generator only compares a few executables with /sw/bin.
      # Keep the original result even when a package shadows a compositor.
      for f in ${config.services.displayManager.sessionData.desktops}/share/wayland-sessions/*.desktop; do
        [[ -f $f ]] || continue
        sed -n 's/^Exec=\([^ ]*\).*/\1/p; s/^TryExec=\([^ ]*\).*/\1/p' "$f"
      done | sort -u > commands
      while IFS= read -r prog; do
        case "$prog" in ${builtins.storeDir}/*/bin/*) ;; *) continue ;; esac
        name=''${prog##*/}
        case "$name" in ""|"."|"..") continue ;; esac
        if [[ -e $profile/bin/$name || -L $profile/bin/$name ]]; then
          (cd "$profile"; find "bin/$name" -maxdepth 0 -printf '%y\0%p\0%l\0') >> entries
        fi
      done < commands
    ''}
    # Keep this a data format, never a shell program. For generated files,
    # unusual links or unrepresentable names, use the complete original.
    fallback() { echo full > "$out"; exit 0; }
    while IFS= read -r -d "" kind && IFS= read -r -d "" name && IFS= read -r -d "" target; do
      case "$name$target" in *$'\t'*|*$'\n'*) fallback ;; esac
      case "$kind:$target" in
        d:) ;;
        l:"$profile"|l:"$profile"/*) fallback ;;
        l:${builtins.storeDir}/*) ;;
        *) fallback ;;
      esac
      printf '%s\t%s\t%s\n' "$kind" "$name" "$target"
    done < entries > links
    sort -u links > "$out"
  '';
  # readFile retains the string context of the store paths in the manifest.
  # Only "replace" already imports build outputs during evaluation.
  links = builtins.readFile manifest;
  compact = pkgs.runCommandLocal "nixith-service-profile" {
    inherit links;
    passAsFile = [ "links" ];
  } ''
    mkdir "$out"
    cd "$out"
    mkdir -p etc share lib/systemd share/systemd bin
    while IFS=$'\t' read -r kind name target; do
      case "$kind" in
        d) mkdir -p -- "$name" ;;
        l) ln -s -- "$target" "$name" ;;
        *) exit 1 ;;
      esac
    done < "$linksPath"
  '';
  selected =
    if config.s6.systemdPackages != "replace" || links == "full\n" then profile else compact;
in
{
  config.system.build.serviceProfile = selected;
  # Upstream adds the system profile to dbus.packages. Both the daemon's
  # restart trigger and NixithOS's activation helpers must see the same view.
  options.services.dbus.packages = lib.mkOption {
    apply = map (p: if toString p == toString profile then selected else p);
  };
}
