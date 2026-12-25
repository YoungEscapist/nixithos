# KDE links tens of thousands of translations into /share. Keep these links
# in one immutable buildEnv, even when the user adds or updates a CLI tool.
{ config, lib, pkgs, ... }:
let
  pathKey = p: builtins.unsafeDiscardStringContext (toString p);
  split = profile:
    let
      packages = profile.chosenOutputs;
      inputs = lib.concatMap (p: p.paths) packages;
      index = pkgs.runCommandLocal "nixith-locale-inputs" {
        roots = lib.concatStringsSep "\n" inputs + "\n";
        passAsFile = [ "roots" ];
      } ''
        : > contributors
        while IFS= read -r p; do
          if [[ -d $p/share/locale ]]; then
            echo "$p"
            echo "$p" >> contributors
          elif [[ -e $p/share/locale || -L $p/share/locale ]]; then
            echo full
          elif [[ -e $p/nix-support/propagated-user-env-packages ]]; then
            echo "$p"
          fi
        done < "$rootsPath" > "$out"
        if [[ $(sort -u contributors | wc -l) -lt 2 ]]; then echo full > "$out"; fi
      '';
      names = lib.splitString "\n" (builtins.readFile index);
      keep = lib.genAttrs (map pathKey names) (_: true);
      # Retain original selection order and priorities. Include propagating
      # roots so buildEnv discovers their implicit packages as usual.
      selected = lib.filter (p: p.paths != [ ]) (map (p: p // {
        paths = lib.filter (path: builtins.hasAttr (pathKey path) keep) p.paths;
      }) packages);
      locales = (pkgs.buildEnv {
        name = "system-locales";
        paths = [ ];
        pathsToLink = [ "/share/locale" ];
        ignoreCollisions = true;
      }).overrideAttrs (_: { chosenOutputs = selected; });
      # A higher-priority file prevents buildEnv from descending into the
      # directories a second time. Exchange it before the usual postBuild.
      marker = pkgs.writeTextDir "share/locale" "";
      priority = lib.foldl' (n: p: lib.min n p.priority) 0 packages - 1;
    in
    if keep ? full then profile else
    profile.overrideAttrs (old: {
      chosenOutputs = [ { paths = [ marker ]; inherit priority; } ] ++ packages;
      postBuild = ''
        test "$(readlink "$out/share/locale")" = "${marker}/share/locale"
        ln -sfn "${locales}/share/locale" "$out/share/locale"
      '' + old.postBuild;
    });
in
{
  options.system.path = lib.mkOption {
    apply = profile:
      if config.s6.systemdPackages == "replace"
        && profile ? chosenOutputs && profile ? overrideAttrs
        && (profile.ignoreCollisions or false) == true && !(profile.includeClosures or false)
        && (profile.extraPrefix or "") == ""
        && lib.elem "/share" (profile.pathsToLink or [ ])
        && !lib.any (s: s == "/share/locale" || lib.hasPrefix "/share/locale/" s) profile.pathsToLink
      then split profile else profile;
  };
}
