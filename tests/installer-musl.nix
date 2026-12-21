# Stage the actual installer payload on a disposable disk, then boot it via UEFI.
{ pkgs ? import (import ../lib/nixpkgs.nix) { } }:
let
  payload = import ../musl/installer.nix { };
in pkgs.runCommand "nixith-musl-installer-uefi" {
  requiredSystemFeatures = [ "kvm" ];
  nativeBuildInputs = with pkgs; [
    fakeroot openssl e2fsprogs dosfstools util-linux mtools qemu_kvm python3
  ];
} ''
  set -euo pipefail
  mkdir -p root/boot "$out"
  cat > stage <<'STAGE'
  set -euo pipefail
  source ${../pkgs/nixith-installer/musl.sh}
  fail() { echo "$@" >&2; exit 1; }
  NI_MODE=erase NI_FIRMWARE=efi NI_FS=ext4 NI_ENCRYPT=0 NI_DRY=0
  NI_PROFILE= NI_DESKTOP=none NI_AUTOLOGIN=0 NI_CHANNEL=stable
  NI_USER=alice NI_HOST=musl-test
  NI_ROOT_HASH=$(openssl passwd -6 -salt testroot testroot)
  NI_USER_HASH=$(openssl passwd -6 -salt testuser testuser)
  musl_preflight ${payload}
  uuid=32a49692-7b67-45ab-874b-f00400fb7823
  musl_deploy ${payload} root "$uuid"
  mv root/boot esp
  mkdir root/boot
  truncate -s 512M root.img
  mkfs.ext4 -q -U "$uuid" -d root root.img
  STAGE
  fakeroot bash stage
  truncate -s 128M esp.img
  mkfs.vfat -F 32 esp.img
  mcopy -s -i esp.img esp/* ::/
  truncate -s 644M disk.img
  printf 'label: gpt\nstart=2048,size=128MiB,type=uefi\nstart=264192,size=512MiB,type=linux\n' | sfdisk disk.img
  dd if=esp.img of=disk.img bs=1M seek=1 conv=notrunc,sparse
  dd if=root.img of=disk.img bs=1M seek=129 conv=notrunc,sparse
  cp ${pkgs.OVMF.fd}/FV/OVMF_VARS.fd vars.fd
  chmod +w vars.fd
  cp ${./musl-vm.py} console.py
  python3 - "$out/serial.log" <<'PY'
  import sys, time
  from console import Console
  vm = Console(["qemu-system-x86_64", "-machine", "q35", "-accel", "kvm",
                "-m", "1024", "-smp", "2", "-nographic", "-no-reboot",
                "-drive", "if=pflash,format=raw,readonly=on,file=${pkgs.OVMF.fd}/FV/OVMF_CODE.fd",
                "-drive", "if=pflash,format=raw,file=vars.fd",
                "-drive", "if=virtio,format=raw,file=disk.img",
                "-nic", "user,model=virtio-net-pci"], sys.argv[1])
  try:
      vm.expect("login: ", timeout=150)
      vm.send("alice")
      vm.expect("Password:")
      time.sleep(0.3)  # Let login finish changing the serial terminal mode.
      vm.send("testuser")
      vm.expect(r"\$ ")
      vm.check('test "$(id -u)" = 1000 && touch "$HOME"/ok && test ! -r /etc/shadow')
      vm.send("exit")
      vm.expect("login: ")
      vm.send("root")
      vm.expect("Password:")
      time.sleep(0.3)  # Let login finish changing the serial terminal mode.
      vm.send("testroot")
      vm.expect("# ")
      vm.check('test "$(hostname)" = musl-test && test -f /home/alice/ok')
      vm.check('test "$(cat /proc/1/comm)" = dinit && test ! -e /bin/bash')
      vm.check('test "$(readlink -f /bin/sh)" = "$(readlink -f /bin/busybox)"')
      vm.check('grep -q " / ext4 " /proc/mounts && test -f /etc/nixith-musl')
      vm.check('ip -4 addr show eth0 | grep -q "inet 10.0.2."')
  finally:
      vm.close()
  PY
''
