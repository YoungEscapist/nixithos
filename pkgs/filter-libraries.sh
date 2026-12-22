# A fixed-size group of files from find -print0. Avoid invoking readelf and
# grep separately for each executable. Keep argv as the sole source of paths.
# Use the original per-file check for unusual names and archive members.
export LC_ALL=C
for path do
  case $path in
    *'
'*) printf '%s\0' "$@"; exit 0 ;;
  esac
done
# readelf only prints file headers when given multiple paths. /dev/null forces
# a header even for the final single input. Some inputs are scripts, so
# readelf returning nonzero for the batch is normal.
readelf -d -- /dev/null "$@" 2>/dev/null | awk '
  BEGIN {
    n=ARGC-1
    for(i=1;i<=n;i++){ path[i]=ARGV[i]; known[ARGV[i]]=1; delete ARGV[i] }
  }
  /^File: / { file=substr($0,7); next }
  /NEEDED.*lib(systemd|udev)\.so/ {
    if (!(file in known)) all=1
    selected[file]=1
  }
  END {
    for(i=1;i<=n;i++) if (all || selected[path[i]]) printf "%s%c",path[i],0
  }
' "$@"
