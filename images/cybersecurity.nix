# The console installer plus the complete offline toolkit in its live shell.
{ config, lib, pkgs, ... }:
{
  imports = [ ./iso.nix ../profiles/cybersecurity ];
  image.baseName = lib.mkOverride 40
    "nixithos-cybersecurity-${config.system.nixos.release}-${pkgs.stdenv.hostPlatform.system}";
  isoImage.volumeID = lib.mkOverride 40
    "nixith-sec-${lib.versions.majorMinor lib.version}-${pkgs.stdenv.hostPlatform.uname.processor}";
}
