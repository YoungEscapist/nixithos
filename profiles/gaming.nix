{ pkgs, ... }:
{
  # Keep the free software choice intact. Steam is a separate opt-in.
  environment.systemPackages = with pkgs; [ mangohud gamescope supertuxkart ];
}
