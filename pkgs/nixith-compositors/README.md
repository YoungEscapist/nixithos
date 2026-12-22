# DWR Rattle and IWC

Both packages build from the DWR Rattle 0.9.0 snapshot in [dwr/](dwr/).
The snapshot includes the NixithOS defaults for foot, fuzzel and swaylock.
The build uses the [pinned Rattle toolchain](../nixith-verified/toolchain.nix)
and the x86-64 Linux bindings for wlroots 0.20.2 and 0.20.3.

IWC applies [iwc.patch](iwc.patch) to the same sources and copies the
[additional modules](iwc/) over the result. The plain IWC and
[IWC + Caelestia](../iwc-caelestia/) sessions share the resulting binary.
When updating DWR, refresh the patch against the new snapshot and run both
compositor checks. From the repository root, build both packages with

```sh
nix-build --no-out-link -E 'let pkgs = import (import ./lib/nixpkgs.nix) {}; in pkgs.callPackage ./pkgs/nixith-compositors {}'
```

DWR runs the ABI, layout, input and headless tests in [checks.rt](dwr/checks.rt).
IWC starts a private Wayland display and three foot windows in
[check-iwc.py](check-iwc.py). This tests the installed control client, layout
changes, canvas position and scale, Lua reload and Caelestia bridge commands.

## IWC controls

Copy the [sample](iwc/config.lua) to `~/.config/iwc/config.lua` or set
`IWC_CONFIG` to a Lua file. Use Super+Shift+R or `iwcctl reload` to apply
changes. A rejected configuration leaves the previous settings active.

- Super+D toggles the canvas for the current workspace. Super+T returns to tiling.
- Super+Ctrl+Arrow pans the canvas. Super+= and Super+Minus zoom, and Super+0 resets the zoom.
- `iwcctl dwindle`, `iwcctl master`, `iwcctl monocle` and `iwcctl niri` select a tiling layout on the active monitor. Set `layout` in Lua for the startup layout.
- Super+Enter starts foot and Super+Space opens fuzzel in both compositors.

This build uses the standard wlroots renderer. Lua settings for rounded
corners and blur are accepted for compatibility and have no visual effect.
