{ lib, stdenv }:

stdenv.mkDerivation {
  pname = "nixith-splash";
  version = "1";
  src = ./.;
  strictDeps = true;
  dontConfigure = true;
  buildPhase = ''
    runHook preBuild
    $CC -std=c11 -O2 -Wall -Wextra -Werror splash.c snow.c -lm -o nixith-splash
    runHook postBuild
  '';
  doCheck = stdenv.buildPlatform.canExecute stdenv.hostPlatform;
  checkPhase = ''
    runHook preCheck
    $CC -std=c11 -O2 -Wall -Wextra -Werror -UNDEBUG snow-test.c snow.c -lm -o snow-test
    ./snow-test
    runHook postCheck
  '';
  installPhase = ''
    install -Dm755 nixith-splash "$out/bin/nixith-splash"
  '';
  meta = {
    description = "NixithOS snowflake for the Linux boot console";
    platforms = lib.platforms.linux;
    mainProgram = "nixith-splash";
  };
}
