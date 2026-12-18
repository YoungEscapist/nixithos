# IWC + Caelestia

The experimental session uses the IWC IPC bridge in [bridge.py](bridge.py) and the default bindings in [config.lua](config.lua). Use `iwc-caelestia-session` from a login console or select IWC + Caelestia in the display manager. A personal `~/.config/iwc/config.lua` takes precedence.

* [iwc.patch](iwc.patch) and the Cargo lock adapt [IWC 0.3.4](https://github.com/YoungEscapist/iwc/tree/2faed4b77a85f48ba87bd8979b21247235aac9e6) for the shell.
* [caelestia.patch](caelestia.patch) ports [Caelestia Shell](https://github.com/caelestia-dots/shell/tree/d999d4878ee4cec134168e60d913714566a8cfa6) to IWC. The port is maintained here independently of upstream.

The patches are distributed under [GNU GPL version 3](COPYING). See [default.nix](default.nix) and the [compositor package](../nixith-compositors/default.nix) for the pinned sources, build inputs and build steps.
