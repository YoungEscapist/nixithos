# nixpkgs' replaceDirectDependencies, with one change: the hash of an old path
# is replaced wherever it stands, not only as part of the path's whole name.
#
# The original rewrites `<hash>-<name>` and nothing else.  Some packages have
# the hash of their own path (or another's) in a form that is not that:
# gtk4's library has `<hash>-gtk4k4-4.22.5/share` in it, from a string the
# linker shared between two others.  Nix finds a reference by the hash alone,
# so the rewritten copy of such a package refers to the original one, and with
# it to everything that was to be replaced.  Replacing the hash too makes the
# stray occurrence point at the new path, as it would have pointed at the old.
#
# The hash is replaced in UTF-16 (little-endian) as well: Qt programs keep
# paths fixed at build time as QStringLiteral, UTF-16 in the binary.
# lxqt-panel looks up its plugins by its own path written so; rewritten in
# UTF-8 only, it went on looking in the original, which is not in the system,
# and its panel came up with no plugins at all.  (Nix finds no reference in
# UTF-16, so the original was never kept alive by it.)
{
  lib,
  runCommandLocal,
  nix,
  narRewriter ? null,
}:

{
  drv,
  replacements ? [ ],
}:
let
  inherit (lib)
    isStringLike
    substring
    stringLength
    optionalString
    escapeShellArgs
    concatMap
    ;

  isNonCaStorePath =
    x:
    if isStringLike x then
      let
        str = toString x;
      in
      builtins.substring 0 1 str == "/" && (dirOf str == builtins.storeDir)
    else
      false;
in
if replacements == [ ] then
  drv
else
  let
    pairs =
      escapeShellArgs (
        [
          drv
          (placeholder "out")
        ]
        ++ concatMap (
          { oldDependency, newDependency }:
          [
            oldDependency
            newDependency
          ]
        ) replacements
      );
    drvName =
      if isNonCaStorePath drv then
        # Reconstruct the name from the actual store path if available.
        substring 33 (stringLength (baseNameOf drv)) (baseNameOf drv)
      else if drv ? drvAttrs.name then
        # Try to get the name from the derivation arguments otherwise (for floating or deferred derivations).
        drv.drvAttrs.name
        + (
          let
            outputName = drv.outputName or "out";
          in
          optionalString (outputName != "out") "-${outputName}"
        )
      else
        throw "cannot reconstruct the derivation name from ${drv}";
  in
  runCommandLocal drvName { nativeBuildInputs = [ nix.out ]; } (
    if narRewriter != null then
      ''
        set -o pipefail
        nix-store --dump ${drv} | ${narRewriter} ${pairs} | nix-store --restore "$out"
      ''
    else
      ''
        # Generate all substitutions in one process. A system unit directory
        # can have hundreds of references. Forking basename and sed for each
        # pair used to dominate the cost of rewriting these small files.
        export LC_ALL=C
        awk '
          function utf16(hash,   i, result) {
            result=substr(hash,1,1)
            for (i=2; i<=length(hash); i++)
              result=result "\\x00" substr(hash,i,1)
            return result
          }
          BEGIN {
            for (i=1; i<ARGC; i+=2) {
              old=ARGV[i]; new=ARGV[i+1]
              sub(/^.*\//, "", old); sub(/^.*\//, "", new)
              if (length(old) != length(new)) {
                print "cannot rewrite " old " to " new ": length does not match" > "/dev/stderr"
                exit 1
              }
              a=substr(old,1,32); b=substr(new,1,32)
              # Most outputs keep their name, so one hash rule per encoding
              # suffices. For a rename, match the full basename first, including
              # in Qt strings. Escape literal dots in basic regular expressions.
              if (substr(old,33) != substr(new,33)) {
                wide=utf16(old)
                gsub(/[.]/, "[.]", wide)
                gsub(/[.]/, "[.]", old)
                print "s|" old "|" new "|g"
                print "s|" wide "|" utf16(new) "|g"
              }
              print "s|" a "|" b "|g"
              print "s|" utf16(a) "|" utf16(b) "|g"
            }
            exit
          }
        ' ${pairs} > rewrite.sed
        nix-store --dump ${drv} | sed -f rewrite.sed | nix-store --restore $out
      ''
  )
