#!@shell@
# systemd-notify - tell the supervisor about readiness from a shell script.

PATH=@path@:$PATH
RUNTIME=@runtime@

# Only non-root helpers need to remain visible for the cgroup check.
flags=()
if (( UID != 0 )); then flags=(--wait); fi
msgs=()
while (( $# )); do
  case $1 in
    --ready) msgs+=("READY=1") ;;
    --reloading) msgs+=("RELOADING=1") ;;
    --stopping) msgs+=("STOPPING=1") ;;
    --status=*) msgs+=("STATUS=${1#*=}") ;;
    --pid) msgs+=("MAINPID=$PPID") ;;
    --pid=*) msgs+=("MAINPID=${1#*=}") ;;
    --booted) exit 1 ;;   # "was the system booted with systemd?"
    --no-block) flags=() ;;
    --uid=*|--exec|--fd=*|--fdname=*) ;;
    -h|--help) echo "systemd-notify [--no-block] [--ready] [--status=TEXT] [--pid[=PID]] [VARIABLE=VALUE…]"; exit 0 ;;
    --) shift; msgs+=("$@"); break ;;
    -*) ;;
    *) msgs+=("$1") ;;
  esac
  shift
done
(( ${#msgs[@]} )) || exit 0
exec unit-sdnotify "${flags[@]}" "${msgs[@]}"
