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

def check_rebuild(init, base, out, port, partial):
    """Validate the realised generation outside the timed interval."""
    ssh = Path(out, "etc/ssh/sshd_config").read_text()
    ports = re.findall(r"(?im)^[ \t]*Port[ \t]+(\d+)[ \t]*(?:#.*)?$", ssh)
    if out == base or ports != [str(port)]:
        raise RuntimeError(f"{init}: expected a new generation with only SSH port {port} in {out}")
    if init == "systemd":
        return
    before = json.loads(Path(base, "nixith/source.json").read_text())
    after = json.loads(Path(out, "nixith/source.json").read_text())
    if partial:
        selections = [layer["only"] for layer in after["layers"]]
        if after["base"] != before["base"] or selections != [["services.openssh.ports"]]:
            raise RuntimeError(f"{init}: unexpected partial rebuild metadata")
    elif after["layers"] or after["base"] == before["base"]:
        raise RuntimeError(f"{init}: expected a fresh base without layers")
    if not Path(base, "s6-db/user").samefile(Path(out, "s6-db/user")):
        raise RuntimeError(f"{init}: changing the SSH port invalidated the user database")

def measure(init, root, tree, pin, base_port, trials, rebuild_only, nixpkgs_arg):
    file = root / "configuration.nix"
    if init == "systemd":
        args = [pin + "/nixos", "-A", "system", "-I", f"nixos-config={file}"]
    else:
        args = [tree + "/lib/nixith.nix", "-A", "system", "--arg", "tree", tree,
                "--argstr" if nixpkgs_arg == "string" else "--arg", "nixpkgs", pin,
                "--argstr", "configuration", str(file)]
    file.write_text(config(init, base_port))
    base, _ = build(*args)
    size = json.loads(run("nix", "path-info", "--extra-experimental-features", "nix-command", "--json", "--json-format", "1", "--closure-size", base))[base]["closureSize"]
    results = {"init": init, "bytes": size, "boots": [], "full": [], "partial": []}
    for trial in range(1, trials + 1):
        for partial in ([False] if init == "systemd" else ([False, True] if trial % 2 else [True, False])):
            port = base_port + trial + max(10, trials) * partial
            file.write_text(config(init, port))
            more = ["--argstr", "only", "services.openssh.ports", "--arg", "previous",
                    str(Path(base, "nixith/source.json").resolve())] if partial else []
            out, seconds = build(*args, *more)
            check_rebuild(init, base, out, port, partial)
            results["partial" if partial else "full"].append(seconds)
        if rebuild_only:
            continue
        vm, _ = build("benchmarks", "--arg", "nixpkgs", pin, "--argstr", "init", init,
                      "--argstr", "trial", str(trial))
        log = run("nix-store", "--read-log", run("nix-store", "-q", "--deriver", vm))
        match = re.search(rf"NIXITH_RESULT {init} {trial} ([\d.]+) (\d+) (\d+)", log)
        if not match:
            raise RuntimeError(f"No measurement from {init} trial {trial}")
        results["boots"].append([float(match[1]), int(match[2]), int(match[3])])
    print("SAMPLE", json.dumps(results), flush=True)

if __name__ == "__main__":
    systems = ("systemd", "s6", "dinit", "runit", "openrc", "finit", "ninit")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--init", choices=systems, help="run just the selected system")
    parser.add_argument("--rebuild-only", action="store_true", help="skip the VM boot tests")
    parser.add_argument("--base-port", type=int, default=2800, help="first port of an unused SSH port range")
    parser.add_argument("--trials", type=int, default=3, help="number of timed trials per configuration")
    parser.add_argument("--nixpkgs", type=Path, help="Nixpkgs store path for both guest and rebuild tests")
    parser.add_argument("--nixpkgs-arg", choices=("path", "string"), default="path",
                        help="pass Nixpkgs to NixithOS rebuilds with --arg (path) or --argstr (string)")
    args = parser.parse_args()
    if args.trials < 1 or args.base_port < 1 or args.base_port + args.trials + max(10, args.trials) > 65535:
        parser.error("choose a positive trial count and a port range within 1..65535")
    selection = args.init
    pin = str(args.nixpkgs.resolve(strict=True)) if args.nixpkgs else run("nix-instantiate", "--eval", "--strict", "--json", "-E",
              "toString (import ./lib/nixpkgs.nix)").strip('"')
    tree = run("nix-store", "--add", str(Path.cwd()))
    with tempfile.TemporaryDirectory() as d:
        for name in ((selection,) if selection else systems):
            measure(name, Path(d), tree, pin, args.base_port, args.trials, args.rebuild_only, args.nixpkgs_arg)
