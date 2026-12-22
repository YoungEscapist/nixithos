# A build-time tool. The rewritten outputs do not depend on Rust or the filter.
{ runCommandCC, rustc }:
runCommandCC "nixith-rewrite-references" { nativeBuildInputs = [ rustc ]; } ''
  rustc --edition 2021 --test --crate-name rewrite_references \
    ${./rewrite-references.rs} -o test-rewriter
  ./test-rewriter
  rustc --edition 2021 -O -C strip=symbols --crate-name rewrite_references \
    ${./rewrite-references.rs} -o "$out"
''
