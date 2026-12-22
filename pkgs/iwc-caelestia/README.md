# IWC + Caelestia

The experimental session uses the IWC IPC bridge in [bridge.py](bridge.py) and the default bindings in [config.lua](config.lua). Use `iwc-caelestia-session` from a login console or select IWC + Caelestia in the display manager. A personal `~/.config/iwc/config.lua` takes precedence.

* Both IWC sessions use the [DWR Rattle base and IWC extensions](../nixith-compositors/). The shell reads the compositor’s JSON state and sends commands through the Wayland session’s control socket.
* [caelestia.patch](caelestia.patch) ports [Caelestia Shell](https://github.com/caelestia-dots/shell/tree/d999d4878ee4cec134168e60d913714566a8cfa6) to IWC. The port is maintained here independently of upstream.

The patches are distributed under [GNU GPL version 3](COPYING). See [default.nix](default.nix) and the [compositor package](../nixith-compositors/default.nix) for the pinned sources, build inputs and build steps.
