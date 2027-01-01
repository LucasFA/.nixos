{
  inputs,
  hostRole,
  pkgs,
  lib,
  config,
  ...
}:

{
  imports = [
    ../../../modules/core
    ../../../modules/restic/client.nix
    ../../../modules/microvm
    ./secureboot.nix
  ];
  lfa.hostRole = hostRole;
  lfa.backups.personalLaptop.enable = false;

  # Coding-agent VMs: `vm` in any directory under ~ runs claude in a VM
  # with that directory shared.
  lfa.microvm = {
    enable = true;
    instances = 4;
  };

  # Disabled for now: keep everything needed to build offline
  programs.nh.clean.enable = false;

  # Slimbook-specific Spanish government authentication
  programs.autofirma = {
    enable = true;
    # EADTrust republished its root certs, so upstream's pinned hashes fail.
    # Leave that provider out until it is fixed there:
    # https://github.com/nix-community/autofirma-nix/issues/1313
    truststore.package =
      let
        truststore = inputs.autofirma-nix.packages.${pkgs.stdenv.hostPlatform.system}.autofirma-truststore;
      in
      truststore.override {
        govTrustedCerts = lib.filter (
          cert: cert.meta.trusted.provider.cif != "B85626240"
        ) truststore.govTrustedCerts;
      };
    firefoxIntegration.enable = true;
  };
  programs.configuradorfnmt = {
    enable = true;
    firefoxIntegration.enable = true;
  };
  programs.firefox.policies.SecurityDevices = {
    "OpenSC PKCS#11" = "${pkgs.opensc}/lib/opensc-pkcs11.so";
    # "DNIeRemote" = "${config.programs.dnieremote.finalPackage}/lib/libdnieremotepkcs11.so";
  };

  networking.hostName = "slimbook";

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "26.05"; # Did you read the comment?

  # Workaround for GNOME autologin: https://github.com/NixOS/nixpkgs/issues/103746#issuecomment-945091229
  #systemd.services."getty@tty1".enable = false;
  #systemd.services."autovt@tty1".enable = false;
}
