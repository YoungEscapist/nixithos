#!@shell@
set -euo pipefail

export PATH="@bin@:$PATH"
export NIXTUI_REPORT="@report@"
export NIXTUI_CONTROL="@control@"
export NIXTUI_NIXITH="@bin@/nixith"
export NIXTUI_NIX_STORE="@nixStore@"
exec "@nixtui@" "$@"
