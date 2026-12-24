{ config, lib, pkgs, ... }:

let
  groups = import ./groups.nix pkgs;
  names = builtins.attrNames groups;
  selected = config.nixithos.profiles.rednix.groups;
in
{
  options.nixithos.profiles.rednix.groups = lib.mkOption {
    type = lib.types.nonEmptyListOf (lib.types.enum names);
    default = names;
    example = [ "files" "logs" ];
    description = ''
      Groups of local diagnostic tools to install. The files group covers
      metadata and archives, logs covers text and JSON, and system provides
      interactive and non-interactive process viewers.
    '';
  };

  config.environment.systemPackages =
    lib.concatMap (name: groups.${name}) (lib.unique selected);
}
