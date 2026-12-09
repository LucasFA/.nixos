{
  config,
  pkgs,
  lib,
  ...
}:
let
  lzbt = config.boot.lanzaboote;
  esp = config.boot.loader.efi.efiSysMountPoint;
in
{
  environment.systemPackages = [
    # For debugging and troubleshooting Secure Boot.
    pkgs.sbctl
  ];

  # Lanzaboote currently replaces the systemd-boot module.
  # This setting is usually set to true in configuration.nix
  # generated at installation time. So we force it to false
  # for now.
  boot.loader.systemd-boot.enable = lib.mkForce false;

  boot.lanzaboote = {
    enable = true;
    pkiBundle = "/var/lib/sbctl";
  };

  # Lanzaboote has no equivalent of systemd-boot.memtest86 / extraFiles, so
  # put a Memtest86+ entry on the ESP ourselves, signed with the same db key
  # so the firmware accepts it under Secure Boot. This deliberately stays out
  # of the bootloader install path: if it fails, it's just a failed unit.
  # lzbt only garbage-collects EFI/nixos and EFI/Linux/nixos-*, so the files
  # survive rebuilds. Runs every boot, and on switch when the script changes.
  systemd.services.memtest86-esp = {
    description = "Install signed Memtest86+ on the ESP";
    wantedBy = [ "multi-user.target" ];
    unitConfig.RequiresMountsFor = esp;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ProtectSystem = "strict";
      ReadWritePaths = [ esp ];
      PrivateTmp = true;
      PrivateNetwork = true;
    };
    script = ''
      dir=${esp}/efi/memtest86
      mkdir -p "$dir" ${esp}/loader/entries
      ${lib.getExe' pkgs.sbsigntool "sbsign"} \
        --key '${toString lzbt.privateKeyFile}' --cert '${toString lzbt.publicKeyFile}' \
        --output "$dir/memtest.efi.tmp" ${pkgs.memtest86plus.efi}
      mv "$dir/memtest.efi.tmp" "$dir/memtest.efi"
      # Plain cp: the ESP is mounted fmask=0077 and vfat rejects chmod to
      # anything else, so `install -m 644` would fail.
      cp ${pkgs.writeText "memtest86.conf" ''
        title Memtest86+
        efi /efi/memtest86/memtest.efi
        sort-key o_memtest86
      ''} ${esp}/loader/entries/memtest86.conf
    '';
  };
}
