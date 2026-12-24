{
  lib,
  runCommand,
  buildPackages,
  terminus_font,
}:

# Retain the wide Cyrillic and box-drawing repertoire of ter-v16n. The
# 256-glyph variants with half blocks lack some of the installer's alphabets.
runCommand "nixith-console-font" {
  nativeBuildInputs = [ buildPackages.python3 ];
  meta = {
    description = "Nixith Console, an 8x16 PSF font for the live console and installer";
    license = lib.licenses.ofl;
    platforms = lib.platforms.linux;
  };
} ''
  mkdir -p "$out/share/consolefonts" "$out/share/doc/nixith-console-font"
  python3 ${./extend.py} \
    ${terminus_font}/share/consolefonts/ter-v16n.psf.gz \
    "$out/share/consolefonts/nixith-8x16.psf"
  tar -xOzf ${terminus_font.src} --wildcards '*/OFL.TXT' > "$out/share/doc/nixith-console-font/OFL.TXT"
  printf '%s\n' 'Nixith Console is derived from Terminus Font.' \
    'Identical bitmaps share slots to make room for half blocks and a check mark.' \
    > "$out/share/doc/nixith-console-font/README"
''
