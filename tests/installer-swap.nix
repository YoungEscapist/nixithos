# The installed glibc profile enables zram in addition to optional disk swap.
# Exercise its generated units, including a second device and custom settings.
{
  name = "installer-swap";
  nodes.machine = { lib, ... }: {
    imports = [ ./configs/minimal-node.nix ];
    networking.useDHCP = false;
    virtualisation = {
      vlans = [ ];
      qemu.networkingOptions = lib.mkForce [ "-nic none" ];
      memorySize = 1024;
    };
    zramSwap = {
      enable = true;
      swapDevices = 2;
      memoryMax = 64 * 1024 * 1024;
      priority = 17;
    };
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("multi-user.target")
    print(machine.succeed("cat /proc/swaps"))
    helper = "/run/current-system/systemd/lib/systemd/systemd-makefs"
    machine.succeed(f"test -x {helper}")
    machine.fail(f"{helper} swap /dev/null")
    machine.fail(f"{helper} ext4 /dev/zram0")
    machine.fail(f"{helper} swap /dev/zram0/../null")
    for name in ("zram0", "zram1"):
        machine.succeed(f"test $(cat /sys/block/{name}/disksize) = 67108864")
        # A second setup must leave an existing swap signature untouched.
        machine.succeed(f"uuid=$(blkid -p -s UUID -o value /dev/{name}) && test -n \"$uuid\" && "
                        f"{helper} swap /dev/{name} && test \"$uuid\" = \"$(blkid -p -s UUID -o value /dev/{name})\"")
        machine.succeed(f"grep -F '[zstd]' /sys/block/{name}/comp_algorithm")
        machine.succeed(f"grep -E '^/dev/{name}[[:space:]].*[[:space:]]17$' /proc/swaps")
    machine.shutdown()
  '';
}
