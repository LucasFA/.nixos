{
  config,
  pkgs,
  lib,
  ...
}:

{
  imports = [
    ./hardware-configuration.nix
  ];

  swapDevices = [
    {
      device = "/var/lib/swapfile";
      size = 16 * 1024; # 16 GiB
    }
  ];

  boot.kernelParams = [
    "quiet" # for plymouth, see BOOT below

    "zswap.enabled=1"
    "zswap.shrinker_enabled=1" # whether to shrink the pool proactively on high memory pressure

    # defaults:
    # "zswap.compressor=zstd"
    # "zswap.max_pool_percent=20" # maximum percentage of RAM that zswap is allowed to use

    # Acer mouse (SINOWEALTH 258a:1007): often times out reading its config
    # (-110), retries + port power cycle take 5-11 s+ or fail outright.
    # n = USB_QUIRK_DELAY_CTRL_MSG: reliable, ~1.8 s to input (g: ~2.4 s)
    "usbcore.quirks=258a:1007:n"
  ];

  hardware.intelgpu.vaapiDriver = "intel-media-driver";
  security.tpm2.enable = true;
  security.tpm2.pkcs11.enable = true;

  services.upower = {
    enable = true;
    percentageCritical = 15;
    percentageAction = 10;
    criticalPowerAction = "PowerOff";
  };

  ######################## BOOT ########################

  boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.extraModulePackages = with config.boot.kernelPackages; [ qc71_slimbook_laptop ];
  boot.kernelModules = [ "qc71_laptop" ];

  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.efi.efiSysMountPoint = "/boot/efi";
  boot.loader.timeout = lib.mkForce 2;

  boot.loader.systemd-boot = {
    enable = true;
    editor = false;
    memtest86.enable = true;
    configurationLimit = 8;
  };

  boot.kernel.sysctl."kernel.sysrq" = 1;

  # Graphical boot splash; also shows the LUKS passphrase prompt if TPM2
  # unlock fails. Press Esc during boot to see the log.
  boot.plymouth = {
    enable = true;
    theme = "infinite_seal";
    themePackages = [
      (pkgs.adi1090x-plymouth-themes.override { selected_themes = [ "infinite_seal" ]; })
    ];
  };
  # Keep kernel/initrd messages from drawing over the splash
  boot.consoleLogLevel = 3;

  ######################## NVIDIA ########################

  services.switcherooControl.enable = true;
  hardware.nvidia = {
    primeBatterySaverSpecialisation = true;
    powerManagement = {
      enable = true;
      finegrained = true;
    };
    nvidiaSettings = true;

    package = config.boot.kernelPackages.nvidiaPackages.stable;
    open = true;
  };

  ######################## HDMI ########################

  hardware.i2c.enable = true;
  environment.systemPackages = [ pkgs.ddcutil ];
  # Turn on external monitor:
  # ddcutil setvcp D6 0x01
  # Turn off external monitor:
  # ddcutil setvcp D6 0x05

  ######################## FILESYSTEMS ########################

  fileSystems."/" = {
    options = [
      "relatime"
      "lazytime"
    ];
  };
  fileSystems."/nix" = {
    device = "/dev/disk/by-uuid/884ae108-21f0-4683-ad71-a39ccd45e910";
    fsType = "btrfs";
    neededForBoot = true;
    options = [ "noatime" ];
  };
  services.btrfs.autoScrub = {
    enable = true;
    fileSystems = [ "/nix" ];
    interval = "monthly";
  };
  fileSystems."/mnt/data" = {
    device = "/dev/disk/by-uuid/0cf1fffe-2c1f-4c9a-b29b-5d63d22dd602";
    fsType = "ext4";
    options = [
      "nofail"
      "noatime"
    ];
  };
  fileSystems."/home/lucasfa/games" = {
    mountPoint = "/home/lucasfa/games";
    fsType = "auto";
    device = "/mnt/data/games";
    options = [
      "bind"
      # Like /mnt/data, which it needs: otherwise a missing data disk still
      # drops boot into emergency mode, through this mount.
      "nofail"
      "noatime"
    ];
  };
}
