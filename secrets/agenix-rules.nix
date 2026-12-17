let
  # Post-quantum (ML-KEM-768 + X25519) age keys, one file each: the public
  # keys are ~2000 characters. age can't mix them with classic (SSH)
  # recipients in one file, so every secret uses these only.
  # keys/*.pub are age recipients files (`age-keygen -y`: one per line,
  # newline-terminated, as `age -R` reads them); publicKeys wants the bare key.
  readKey = file: builtins.replaceStrings [ "\n" ] [ "" ] (builtins.readFile file);
  # A server's key, once it has one (generated on it, see TODO.md). Until
  # then it can't decrypt its secrets, and its config refuses to evaluate
  # (modules/core/agenix), so it keeps running its current generation.
  keyIfPresent = file: if builtins.pathExists file then [ (readKey file) ] else [ ];

  # ~/.config/age/keys.txt; its Bitwarden copy is the recovery key.
  slimbook = readKey ./keys/slimbook.pub;
  # /var/lib/agenix/host.key on each server.
  servers = keyIfPresent ./keys/server-nuc1.pub ++ keyIfPresent ./keys/server-node804.pub;

  recipients = {
    desktop = [ slimbook ];
    # Also slimbook, to edit and re-encrypt them.
    shared = [ slimbook ] ++ servers;
  };
in
{
  "gmailAddress.age".publicKeys = recipients.shared;
  "protonVPNPrivateKeyFile.age".publicKeys = recipients.shared;
  "wireless.conf.age".publicKeys = recipients.desktop;
  "claude-oauth-token.age".publicKeys = recipients.desktop;
  "gh-token.age".publicKeys = recipients.desktop;

  "restic/htpasswd.age".publicKeys = recipients.shared;
  "restic/passwordFile.age".publicKeys = recipients.shared;
  "restic/environmentFile.age".publicKeys = recipients.shared;
  "restic/backblazeCredentials.age".publicKeys = recipients.shared;
}
