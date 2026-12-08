{
  nixpkgs,
  spec,
}:
let
  request = builtins.fromJSON spec;
  base = import nixpkgs { };
  inherit (base) lib;
  parts = lib.splitString ".";
  package = packages: name:
    let
      value = lib.attrByPath (parts name) null packages;
    in
    if lib.isDerivation value then value else throw "nixith: '${name}' is not a package in this package set";

  source = original: change:
    if change ? git || change ? rev || change ? ref then
      builtins.fetchGit (
        {
          url = change.git or original.src.gitRepoUrl or (
            throw "nixith: supply --with-git-url for '${original.name}'"
          );
          submodules = true;
        }
        // lib.optionalAttrs (change ? rev) { inherit (change) rev; allRefs = true; }
        // lib.optionalAttrs (change ? ref) { inherit (change) ref; }
      )
    else if change ? hash then
      base.fetchurl { url = change.source; hash = change.hash; }
    else
      builtins.path {
        path = change.source;
        name = lib.strings.sanitizeDerivationName (baseNameOf change.source);
      };

  rewrite = original: change:
    if change ? input then
      package base change.input
    else
      original.overrideAttrs (old: {
        src = source original change;
      } // lib.optionalAttrs (change ? version) {
        inherit (change) version;
      });

  # A package set that exposes overrideScope can rewire dependencies between
  # its members. Plain sets have no such facility and are rejected explicitly.
  overlay = prefix: changes: final: prev:
    let
      groups = lib.groupBy (entry: builtins.head entry.path) changes;
    in
    lib.mapAttrs (
      name: entries:
      let
        qualified = lib.concatStringsSep "." (prefix ++ [ name ]);
        entry = builtins.head entries;
        direct = builtins.filter (item: builtins.length item.path == 1) entries;
        original = lib.attrByPath [ name ] null prev;
      in
      if direct != [ ] then
        if builtins.length entries != 1 then
          throw "nixith: conflicting package and scope transformations at '${qualified}'"
        else
          rewrite (package prev name) entry.change
      else if builtins.isAttrs original && original ? overrideScope then
        original.overrideScope (overlay (prefix ++ [ name ]) (
          map (item: item // { path = builtins.tail item.path; }) entries
        ))
      else
        throw "nixith: '${qualified}' does not expose a package scope that can be transformed"
    ) groups;

  changes = lib.mapAttrsToList (name: change: { path = parts name; inherit change; }) request.changes;
  withChanges = items: if items == [ ] then base else base.extend (overlay [ ] items);
  pkgs = withChanges changes;
  selected = map (package pkgs) request.packages;
  requireTransformations = lib.all (
    entry:
    let
      without = withChanges (builtins.filter (other: other.path != entry.path) changes);
    in
    lib.assertMsg
      (lib.any (name: (package without name).drvPath != (package pkgs name).drvPath) request.packages)
      "nixith: transformation at '${lib.concatStringsSep "." entry.path}' does not affect a selected package"
  ) changes;
in
assert requireTransformations;
{
  inherit selected;
  shell = pkgs.mkShellNoCC { packages = selected; };
}
