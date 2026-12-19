set -euo pipefail
work=$PWD
source "$helper"
cd "$work"
prove() {
    "$compiler" theorem --crate-name policy --output "$work/$1.theorem" "${logic[@]}" \
        --antt "Lib.antt=$proofs/Lib.antt" "$2"
}
prove policy "$policy"
# A type-correct mutant restarts a reload-only service.
sed 's/else if reload { 4 }/else if reload { 7 }/' "$policy" > broken.rt
if prove broken "$work/broken.rt" >broken.log 2>&1; then
    echo "mutant passed verification" >&2
    exit 1
fi
grep -q 'change-ensures-policy' broken.log || { cat broken.log >&2; exit 1; }
echo "PASS AnTT contracts and negative control"
cp policy.theorem "$out"
