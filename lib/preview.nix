# A disposable VM for the candidate configuration. Reuse qemu-vm's guest
# support, but construct the host command separately. An existing vmVariant,
# extra QEMU drives/options and host environment flags never enter that command.
{ base, hostPkgs, headless ? false, user ? null }:
let
  inherit (hostPkgs) lib;
  normal = lib.filterAttrs (_: u: u.isNormalUser) base.config.users.users;
  users = builtins.attrNames normal;
  autologin = base.config.services.displayManager.autoLogin;
  requested =
    if user != null then user
    else if autologin.enable && autologin.user != null && normal ? ${autologin.user}
      then autologin.user
    else if builtins.length users == 1 then builtins.head users
    else null;
  login =
    if requested == null then
      if base.config.users.users ? nixith-preview then
        throw "nixith preview: choose a normal account with --user NAME"
      else "nixith-preview"
    else if normal ? ${requested} then requested
    else throw "nixith preview: --user must name a normal user in this configuration";

  guest = base.extendModules {
    modules = [
      ({ modulesPath, config, options, lib, ... }:
        let
          # Partial rebuild layers use priority 1, stronger than mkForce.
          vm = lib.mkOverride 0;
          graphical = !headless && config.nixithos.desktop.displayManager != "none";
        in {
          imports = [ (modulesPath + "/virtualisation/qemu-vm.nix") ];

          virtualisation = {
            graphics = vm (!headless);
            diskImage = vm null;
            useBootLoader = vm false;
            useEFIBoot = vm false;
            mountHostNixStore = vm false;
            useNixStoreImage = vm true;
            writableStore = vm true;
            writableStoreUseTmpfs = vm true;
            sharedDirectories = vm { };
            useHostCerts = vm false;
            forwardPorts = vm [ ];
            emptyDiskImages = vm [ ];
            qemu.guestAgent.enable = vm false;
            qemu.networkingOptions = vm [ "-nic none" ];
          };

          # Nothing from hardware-configuration.nix may become a guest disk.
          fileSystems = vm {
            "/" = { device = "tmpfs"; fsType = "tmpfs"; options = [ "mode=0755" ]; };
            "/nix/.ro-store" = {
              device = "/dev/disk/by-label/nix-store";
              fsType = "erofs";
              options = [ "ro" ];
              neededForBoot = true;
            };
            "/nix/store".overlay = {
              lowerdir = [ "/nix/.ro-store" ];
              upperdir = "/nix/.rw-store/upper";
              workdir = "/nix/.rw-store/work";
            };
          };
          swapDevices = vm [ ];
          boot.resumeDevice = vm "";
          boot.loader = {
            grub.enable = vm false;
            systemd-boot.enable = vm false;
            limine.enable = vm false;
            refind = lib.mkIf (options.boot.loader ? refind.enable) { enable = vm false; };
            efi.canTouchEfiVariables = vm false;
          };
          boot.initrd = {
            luks.devices = vm { };
            secrets = vm { };
            availableKernelModules = vm [ "virtio_pci" "virtio_blk" "virtio_rng" "erofs" "overlay" "virtio_input" "xhci_pci" "usbhid" ];
            kernelModules = vm (lib.optional (!headless) "virtio_gpu");
          };
          boot.kernelModules = vm [ ];
          nixithos.bootAssessment.enable = vm false;
          nixithos.snapshots.enable = vm false;
          nixithos.bootSplash.enable = lib.mkIf headless (vm false);
          networking.useDHCP = vm false;
          services.getty = {
            autologinUser = vm login;
            autologinOnce = vm false;
            kernelConsole = vm headless;
          };
          users.users.nixith-preview = lib.mkIf (requested == null) {
            isNormalUser = true;
            description = "NixithOS preview";
            extraGroups = [ "video" "audio" ];
          };
          services.displayManager.autoLogin = {
            enable = vm graphical;
            user = vm (if graphical then login else null);
          };
          environment.sessionVariables = lib.mkIf (!headless) {
            WLR_RENDERER_ALLOW_SOFTWARE = vm "1";
            LIBGL_ALWAYS_SOFTWARE = vm "1";
          };
          systemd.defaultUnit = lib.mkIf headless (vm "multi-user.target");
        })
    ];
  };
  inherit (guest.config.system.build) toplevel;
  registration = hostPkgs.closureInfo { rootPaths = [ toplevel ]; };
  closure = hostPkgs.closureInfo { rootPaths = [ toplevel registration ]; };
  pack = import "${toString hostPkgs.path}/nixos/lib/erofs-store-image.nix" {
    inherit hostPkgs;
    storePaths = "${closure}/store-paths";
    label = "nix-store";
    destination = "store.img";
  };
  consoles = if headless then "console=tty0 console=ttyS0,115200n8" else "video=Virtual-1:1440x900@60 console=tty0";
  runner = hostPkgs.writeShellScriptBin "nixith-preview" ''
    set -euo pipefail
    export PATH=${lib.makeBinPath [ hostPkgs.coreutils ]}
    if (( EUID == 0 )); then echo 'Run nixith preview without sudo.' >&2; exit 1; fi
    [[ $# == 2 && $1 =~ ^[1-9][0-9]*$ && $2 =~ ^[1-9][0-9]*$ ]] || exit 2
    umask 077
    dir=$(mktemp -d -t nixith-guest.XXXXXXXX)
    trap 'rm -rf -- "$dir"' EXIT
    dir=$(realpath -e -- "$dir")
    cd "$dir"
    size=$(<${closure}/total-nar-size)
    free=$(df --output=avail -B1 . | tail -n 1)
    if (( size > free )); then
      echo "nixith preview needs about $(numfmt --to=iec "$size") free. Set TMPDIR to a larger filesystem." >&2
      exit 1
    fi
    echo "Preparing a read-only Nix store ($(numfmt --to=iec "$size"))..." >&2
    ${pack}
    echo ${lib.escapeShellArg "NixithOS preview · ${login} · no network · changes discarded on exit"} >&2
    if [[ -r /dev/kvm && -w /dev/kvm ]]; then
      accel=(-accel kvm -cpu host)
    else
      echo 'KVM is unavailable. Using software emulation.' >&2
      accel=(-accel tcg -cpu max)
    fi
    ${if headless then ''
      echo 'Press Ctrl+A then X to quit.' >&2
      display=(-display none -chardev stdio,id=console,mux=on,signal=off -serial chardev:console)
    '' else ''
      display=(-display gtk,gl=off,clipboard=off,zoom-to-fit=off -device virtio-vga,xres=1440,yres=900
        -device qemu-xhci -device usb-tablet -device virtio-keyboard-pci)
    ''}
    ${hostPkgs.qemu_kvm}/bin/qemu-system-x86_64 \
      -name 'NixithOS preview' -no-user-config -nodefaults -no-reboot \
      -machine q35 "''${accel[@]}" -m "$1" -smp "$2" \
      -nic none -monitor none "''${display[@]}" -device virtio-rng-pci \
      -drive if=none,id=store,file=store.img,format=raw,readonly=on \
      -device virtio-blk-pci,drive=store \
      -kernel ${toplevel}/kernel -initrd ${toplevel}/initrd \
      -append "$(cat ${toplevel}/kernel-params) init=${toplevel}/init regInfo=/nix/.ro-store/${baseNameOf registration}/registration ${consoles}"
  '';
in
if hostPkgs.stdenv.hostPlatform.system != "x86_64-linux"
   || guest.pkgs.stdenv.hostPlatform.system != "x86_64-linux" then
  throw "nixith preview currently supports x86_64-linux hosts and guests"
else runner // { inherit guest login; }
