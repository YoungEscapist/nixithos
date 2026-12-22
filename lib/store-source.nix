# Interpolating a Nix path normally copies it to the store. A literal
# --arg nixpkgs /nix/store/... already names a store root. Keep its input
# context for generated files without hashing the entire tree again.
# Preserve the usual handling of local checkouts and strings from flakes.
src:
let
  path = toString src;
in
if builtins.isPath src && dirOf path == builtins.storeDir then
  builtins.appendContext path { ${path}.path = true; }
else
  src
