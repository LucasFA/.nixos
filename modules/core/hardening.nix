{
  config,
  lib,
  pkgs,
  ...
}:
# Also imported by the microVM guests (modules/microvm/guest.nix).
let
  # Hybrid post-quantum key exchange: secure as long as either half holds.
  # The NSA advisory of 2026-12-02 implies 256-bit elliptic curves (P-256,
  # X25519, Ed25519) are likely weakened by a classical attack, see
  # https://words.filippo.io/nsa-advisory/ ; ML-KEM/sntrup761 are not affected.
  pqKex = [
    "mlkem768x25519-sha256"
    "sntrup761x25519-sha512"
    "sntrup761x25519-sha512@openssh.com"
  ];
in
{
  options.lfa.hardening.sshHostKeys = lib.mkOption {
    type = with lib.types; listOf (attrsOf (either str int));
    description = ''
      sshd host keys, preferred first. Default for services.openssh.hostKeys;
      the microVMs keep the types and file names but store them elsewhere.
    '';
    default = [
      {
        path = "/etc/ssh/ssh_host_mldsa44_ed25519_key";
        type = "mldsa44-ed25519";
      }
      # Mozilla: RSA-4096 "not believed to be at immediate risk".
      {
        path = "/etc/ssh/ssh_host_rsa_key";
        type = "rsa";
        bits = 4096;
      }
      # Still needed: agenix decrypts with it (modules/core/agenix).
      {
        path = "/etc/ssh/ssh_host_ed25519_key";
        type = "ed25519";
      }
    ];
  };

  config = {
    programs.ssh = {
      # Explicit lists (not "-" removals) so the order is ours. Classical
      # fallbacks for servers without PQ: P-384/P-521 and large DH groups
      # ahead of X25519/P-256, as Mozilla now does for TLS.
      kexAlgorithms = pqKex ++ [
        "ecdh-sha2-nistp384"
        "ecdh-sha2-nistp521"
        "diffie-hellman-group18-sha512"
        "diffie-hellman-group16-sha512"
      ];
      # ssh still prefers the key types it already has in known_hosts; drop a
      # host's ssh-ed25519 line once it serves ssh-mldsa44-ed25519 (learned via
      # UpdateHostKeys) to actually switch. Then remove ssh-ed25519 here.
      hostKeyAlgorithms = [
        "ssh-mldsa44-ed25519-cert"
        "ssh-mldsa44-ed25519"
        "ecdsa-sha2-nistp384"
        "ecdsa-sha2-nistp521"
        "rsa-sha2-512"
        "rsa-sha2-256"
        "ssh-ed25519" # until every host and known_hosts entry is rotated
      ];
      macs = [
        "-hmac-sha1"
        "hmac-sha1-etm@openssh.com"
        "umac-64@openssh.com"
        "umac-64-etm@openssh.com"
        "hmac-sha2-512"
        "hmac-sha2-256"
        "umac-128@openssh.com"
      ];
    };

    # Only takes effect where sshd is enabled (servers, microVM guests).
    services.openssh = {
      settings.KexAlgorithms = pqKex; # no classical-only fallback
      hostKeys = lib.mkDefault config.lfa.hardening.sshHostKeys;
    };

    # eMudhra intermediate CA key compromise (2026-10-20): https://emudhra.we-have-a-problem.com/
    # Remove once nixpkgs' cacert drops/blocks the affected intermediates (tracked in TODO.md).
    # cacert >= 3.131.1 already dropped emSign, and its build fails on blacklist entries it doesn't contain.
    security.pki.caCertificateBlacklist =
      lib.optional (lib.versionOlder pkgs.cacert.version "3.131.1") "emSign ECC Root CA - G3"
      ++ [ "Comodo AAA Services root" ];
  };
}
