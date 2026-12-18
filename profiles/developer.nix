{ pkgs, ... }:
{
  environment.systemPackages = with pkgs; [ git ripgrep jq gnumake gcc python3 ];
}
