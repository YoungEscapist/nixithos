# Settings written by the nixtui editor are scoped to a file-based system.
settingsFile:
{ lib, pkgs, ... }:
let
  settings = builtins.fromJSON (builtins.readFile settingsFile);
  split = lib.splitString ".";
  package = name: lib.attrByPath (split name) (throw "nixtui: unknown package '${name}'") pkgs;
  service = name: enabled:
    lib.setAttrByPath ([ "services" ] ++ split name ++ [ "enable" ]) (lib.mkOverride 90 enabled);
in
{
  config = lib.mkMerge (
    lib.mapAttrsToList service settings.services
    ++ [ { environment.systemPackages = map package settings.packages; } ]
  );
}
