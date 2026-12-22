{ runCommandCC, rustc }:
runCommandCC "ninit" { nativeBuildInputs = [ rustc ]; } ''
  mkdir -p "$out/bin"
  cd "$TMPDIR"
  $CC -O2 -Wall -Wextra -Werror -c ${./linux.c} -o linux.o
  rustc --edition 2021 --crate-name ninit -O -C strip=symbols -C link-arg=linux.o \
    ${./.}/main.rs -o "$out/bin/ninit"
  ln -s ninit "$out/bin/ninitctl"
''
