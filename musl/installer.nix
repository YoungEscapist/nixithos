# A locked, offline payload. Password hashes are applied only to the target.
{ system ? builtins.currentSystem }:
let
  target = import ./. {
    inherit system;
    configuration = {
      hostname = "nixith";
      console = "tty1";
      kernelModules = [
        "virtio_pci" "virtio_net" "virtio_blk" "virtio_scsi" "sd_mod"
        "ahci" "nvme" "ext4" "af_packet" "xhci_pci" "usbhid" "hid_generic"
        "e1000" "e1000e" "r8169"
      ];
      services.serial = {
        command = [ "/bin/getty" "-L" "ttyS0" "115200" "vt100" ];
        restart = true;
        stopSignal = "HUP";
        stopTimeout = 5;
      };
    };
  };
  pkgs = target.hostPkgs;
in pkgs.runCommand "nixith-musl-installer-payload" { } ''
  mkdir -p "$out/esp/EFI/BOOT"
  ln -s ${target.rootfs} "$out/rootfs"
  cp ${target.kernelImage} "$out/esp/vmlinuz"
  cp ${target.initrd}/initrd "$out/esp/initrd"
  cp ${pkgs.limine}/share/limine/BOOTX64.EFI "$out/esp/EFI/BOOT/"
''
