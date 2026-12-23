{
  stdenv,
  pkg-config,
  bash,
  s6,
  skawarePackages,
}:
stdenv.mkDerivation {
  name = "nixith-s6-status";
  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ bash.dev s6 skawarePackages.skalibs ];
  dontUnpack = true;
  dontConfigure = true;
  buildPhase = ''
    $CC -O2 -Wall -Wextra -shared $(pkg-config --cflags bash) \
      ${./s6-status.c} -ls6 -o s6-status.so
  '';
  installPhase = ''
    install -Dm755 s6-status.so "$out/lib/s6-status.so"
  '';
}
