{ config, lib, pkgs, ... }:

let
  names = builtins.attrNames (import ./catalog.nix);
in
{
  options.nixithos.profiles.cybersecurity.groups = lib.mkOption {
    type = lib.types.nonEmptyListOf (lib.types.enum names);
    default = names;
    example = [ "detection" "integrity" "logs" ];
    description = ''
      Groups of local defensive tools. The default includes every group.
      Run nixith-security for a list of the selected commands.
    '';
  };

  config.environment.systemPackages =
    import ./packages.nix pkgs config.nixithos.profiles.cybersecurity.groups;
}
