# A local subset inspired by RedNix. Both the installed profile and
# development shells use the packages from the selected NixithOS channel.
pkgs:
{
  files = with pkgs; [ exiv2 fd file unzip ];
  logs = with pkgs; [ bat jq lnav ripgrep ];
  system = with pkgs; [ htop procs ];
}
