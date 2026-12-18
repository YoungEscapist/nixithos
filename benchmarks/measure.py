#!/usr/bin/env python3
"""Run from a clean source tree. No system profiles or boot entries are changed."""
import argparse
import json
from pathlib import Path
import re
import subprocess as sp
import tempfile
import time

def run(*args):
    return sp.check_output(args, text=True).strip()

def build(*args):
    start = time.monotonic()
    out = run("nix-build", "--no-out-link", *args)
    return out, round(time.monotonic() - start, 2)

def config(init, value):
    backend = "" if init == "systemd" else f'nixithos.init = "{init}";'
    return """{ modulesPath, pkgs, ... }: {
      imports = [ (modulesPath + "/profiles/minimal.nix") ];
      system.stateVersion = "26.11";
      boot.loader.grub.enable = false;
      fileSystems."/" = { device = "/dev/disk/by-label/nixos"; fsType = "ext4"; };
      services.openssh.enable = true;
      services.openssh.ports = [ %d ];
      %s
    }""" % (value, backend)

def measure(init, root, tree, pin):
    file = root / "configuration.nix"
    if init == "systemd":
        args = [pin + "/nixos", "-A", "system", "-I", f"nixos-config={file}"]
    else:
        args = [tree + "/lib/nixith.nix", "-A", "system", "--arg", "tree", tree,
                "--arg", "nixpkgs", pin, "--argstr", "configuration", str(file)]
    file.write_text(config(init, 2800))
    base, _ = build(*args)
    size = json.loads(run("nix", "path-info", "--extra-experimental-features", "nix-command", "--json", "--json-format", "1", "--closure-size", base))[base]["closureSize"]
    results = {"init": init, "bytes": size, "boots": [], "full": [], "partial": []}
    for trial in range(1, 4):
        for partial in ([False] if init == "systemd" else ([False, True] if trial % 2 else [True, False])):
            file.write_text(config(init, 2800 + trial + 10 * partial))
            more = ["--argstr", "only", "services.openssh.ports", "--arg", "previous",
                    str(Path(base, "nixith/source.json").resolve())] if partial else []
            out, seconds = build(*args, *more)
            assert out != base
            results["partial" if partial else "full"].append(seconds)
        vm, _ = build("benchmarks", "--argstr", "init", init, "--argstr", "trial", str(trial))
        log = run("nix-store", "--read-log", run("nix-store", "-q", "--deriver", vm))
        match = re.search(rf"NIXITH_RESULT {init} {trial} ([\d.]+) (\d+) (\d+)", log)
        if not match:
            raise RuntimeError(f"No measurement from {init} trial {trial}")
        results["boots"].append([float(match[1]), int(match[2]), int(match[3])])
    print("SAMPLE", json.dumps(results), flush=True)

if __name__ == "__main__":
    systems = ("systemd", "s6", "dinit", "runit", "openrc", "finit")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--init", choices=systems, help="run just the selected system")
    selection = parser.parse_args().init
    pin = run("nix-instantiate", "--eval", "--strict", "--json", "-E",
              "toString (import ./lib/nixpkgs.nix)").strip('"')
    tree = run("nix-store", "--add", str(Path.cwd()))
    with tempfile.TemporaryDirectory() as d:
        for name in ((selection,) if selection else systems):
            measure(name, Path(d), tree, pin)
