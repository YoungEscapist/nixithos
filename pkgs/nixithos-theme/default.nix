# The look of NixithOS, out of its mark (../../branding/nixithos-symbolic.svg): white
# lines on black, and nothing else.  Pictures for every place that shows
# something before or around a desktop:
#
#   share/backgrounds/nixithos/   wallpapers (16:9 at 3840x2160, 21:9 at 2560x1080)
#   share/nixithos/limine/        the background of Limine's menu
#   share/nixithos/grub/          a GRUB theme (theme.txt, its pictures and fonts)
#   share/nixithos/refind/        rEFInd's banner, selection and icons
#   share/nixithos/ly/nixithos.dur  the mark in characters, for ly's dur_file
#
# Colours: background #0a0a0b, lines #a4a4aa, text #c8c8cc, dim #5a5a5e.
{
  runCommand,
  imagemagick,
  librsvg,
  python3,
  grub2,
  dejavu_fonts,
}:

runCommand "nixithos-theme"
  {
    nativeBuildInputs = [
      imagemagick
      librsvg
      python3
      grub2
    ];
    sans = "${dejavu_fonts}/share/fonts/truetype/DejaVuSans.ttf";
    mono = "${dejavu_fonts}/share/fonts/truetype/DejaVuSansMono.ttf";
  }
  ''
    # Use the same vector source as the installer and the live ISO.
    rsvg-convert -b black -w 1200 -h 1200 ${../../branding/nixithos-symbolic.svg} -o mark.png

    # mark <size> <colour> <glow 0..1>: the mark in a colour, on transparency,
    # with a soft glow of its own lines under it
    mark() {
      magick \( mark.png -filter Lanczos -resize "$1x$1" -blur 0x$(( $1 / 55 )) \
                 -evaluate multiply "$3" -alpha copy -fill "$2" -colorize 100 \) \
             \( mark.png -filter Lanczos -resize "$1x$1" -alpha copy -fill "$2" -colorize 100 \) \
             -compose over -composite "$4"
    }
    # vignette <w> <h>: a darkening towards the corners, to multiply with
    vignette() {
      d=$(( ($1 > $2 ? $1 : $2) * 3 / 2 ))
      magick -size "''${d}x''${d}" radial-gradient:'#ffffff'-'#8a8a8a' \
        -gravity center -crop "$1x$2+0+0" +repage "$3"
    }

    # ── wallpapers ──────────────────────────────────────────────────────
    out_bg=$out/share/backgrounds/nixithos
    mkdir -p $out_bg
    wall() { # <w> <h> <mark size> <out>
      mark "$3" '#a4a4aa' 0.55 m.png
      vignette "$1" "$2" v.png
      magick -size "$1x$2" xc:'#0a0a0b' m.png -gravity center -composite \
        v.png -compose multiply -composite -type TrueColor "$4"
    }
    wall 3840 2160 1000 $out_bg/nixithos.png
    wall 2560 1080 560 $out_bg/nixithos-21x9.png
    # the mark small, the screen nearly empty
    wall 3840 2160 520 $out_bg/nixithos-small.png

    # ── Limine ──────────────────────────────────────────────────────────
    # (centred, not stretched: the menu is drawn over the middle of the
    # screen, so the mark is dim; the rest of a wider screen is the backdrop)
    mkdir -p $out/share/nixithos/limine
    mark 560 '#333337' 0.35 m.png
    magick -size 1920x1080 xc:'#0a0a0b' m.png -gravity center -composite \
      PNG24:$out/share/nixithos/limine/background.png

    # ── GRUB ────────────────────────────────────────────────────────────
    g=$out/share/nixithos/grub
    mkdir -p $g
    mark 400 '#a4a4aa' 0.5 m.png
    magick -size 1920x1080 xc:'#0a0a0b' m.png -gravity north -geometry +0+110 -composite \
      -font "$sans" -pointsize 30 -kerning 14 -fill '#c8c8cc' -gravity north -annotate +0+560 'NIXITHOS' \
      PNG24:$g/background.png
    # GRUB needs 8-bit RGB here. A 16-bit image corrupts the edges and
    # indexed tiles can make the selection disappear altogether.
    for p in n ne c e s se; do
      magick -size 4x4 xc:'#242427' PNG24:$g/select_$p.png
    done
    for p in nw w sw; do
      magick -size 4x4 xc:'#242427' -fill '#c8c8cc' -draw 'rectangle 0,0 2,3' PNG24:$g/select_$p.png
    done
    grub-mkfont -s 20 -n "NixithOS Sans" -o $g/sans-20.pf2 "$sans"
    grub-mkfont -s 16 -n "NixithOS Sans" -o $g/sans-16.pf2 "$sans"
    grub-mkfont -s 16 -n "NixithOS Mono" -o $g/mono-16.pf2 "$mono"
    cat > $g/theme.txt <<'EOF'
    # NixithOS: the mark above, the menu below it, nothing else
    desktop-image: "background.png"
    # Keep the top and bottom of the mark in the same place on ultrawide displays.
    desktop-image-scale-method: "fitheight"
    desktop-color: "#0a0a0b"
    title-text: ""
    terminal-font: "NixithOS Mono Regular 16"
    terminal-box: "select_*.png"

    + boot_menu {
      left = 25%
      width = 50%
      top = 62%
      height = 26%
      item_font = "NixithOS Sans Regular 20"
      item_color = "#a4a4aa"
      selected_item_font = "NixithOS Sans Regular 20"
      selected_item_color = "#f0f0f2"
      item_height = 36
      item_padding = 10
      item_spacing = 12
      icon_width = 0
      icon_height = 0
      item_icon_space = 12
      selected_item_pixmap_style = "select_*.png"
      scrollbar = false
    }

    + label {
      id = "__timeout__"
      left = 0
      top = 93%
      width = 100%
      align = "center"
      font = "NixithOS Sans Regular 16"
      color = "#88888e"
      text = "%d"
    }
    EOF

    # ── rEFInd ──────────────────────────────────────────────────────────
    r=$out/share/nixithos/refind
    mkdir -p $r/icons
    # rEFInd positions a native-size banner above the first row. Keep the
    # snowflake on the OS tile so the two never overlap on short displays.
    magick -size 440x80 xc:'#0a0a0b' -font "$sans" -pointsize 30 -kerning 14 \
      -fill '#c8c8cc' -gravity center -annotate +7+0 'NIXITHOS' PNG24:$r/background.png
    mark 108 '#dadade' 0.25 m.png
    magick m.png -gravity center -background none -extent 128x128 PNG32:$r/icons/os_linux.png
    cp $r/icons/os_linux.png $r/icons/os_nixos.png
    cp $r/icons/os_linux.png $r/icons/os_unknown.png
    magick -size 144x144 xc:none -fill '#1d1d20' -stroke '#525259' -strokewidth 2 \
      -draw 'roundrectangle 1,1 142,142 18,18' PNG32:$r/selection_big.png
    magick -size 64x64 xc:none -fill '#29292d' -stroke '#77777e' -strokewidth 2 \
      -draw 'roundrectangle 1,1 62,62 10,10' PNG32:$r/selection_small.png

    # Include the three showtools icons and the navigation arrows used
    # when there are more generations than fit on one screen.
    menu_icon() {
      cat <<EOF | rsvg-convert -o "$r/icons/$1.png"
    <svg xmlns="http://www.w3.org/2000/svg" width="48" height="48" viewBox="0 0 24 24">
      <path d="$2" fill="none" stroke="#c8c8cc" stroke-width="1.6"
            stroke-linejoin="round" stroke-linecap="round"/>
    </svg>
    EOF
    }
    menu_icon func_shutdown 'M12 3v9 M7 5.75a8.25 8.25 0 1 0 10 0'
    menu_icon func_reset 'M4 5v5h5 M4.3 10a8 8 0 1 1 .8 6'
    menu_icon func_firmware 'M5 5h14v14H5Z M9 9h6v6H9Z M9 2v3m6-3v3m-6 14v3m6-3v3M2 9h3m-3 6h3m14-6h3m-3 6h3'
    menu_icon arrow_left 'M15 5l-7 7 7 7'
    menu_icon arrow_right 'M9 5l7 7-7 7'

    # ── ly ──────────────────────────────────────────────────────────────
    mkdir -p $out/share/nixithos/ly
    python3 ${../../branding/mkdur.py} 61 $out/share/nixithos/ly/nixithos.dur
  ''
