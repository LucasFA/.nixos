{
  config,
  pkgs,
  lib,
  inputs,
  self,
  hostRole,
  ...
}:
let
  user = config.users.users.lucasfa;
  inherit (config.networking) hostName;

  # The host's post-quantum age key; its public half is
  # secrets/keys/<hostName>.pub. Unencrypted, so activation can decrypt with
  # it unattended. Desktops: the user's (also for `agenix -e`); servers: a
  # root-only one, generated on the server (see TODO.md).
  hostKey = if hostRole == "desktop" then "${user.home}/.config/age/keys.txt" else serverKey;
  serverKey = "/var/lib/agenix/host.key";
  # Classic SSH keys, for files not re-encrypted yet (see TODO.md).
  sshKeys = [
    "${user.home}/.ssh/id_ed25519"
    "/etc/ssh/ssh_host_ed25519_key"
  ];

  agenix = inputs.agenix.packages.${pkgs.stdenv.hostPlatform.system}.default;
  # On its own, agenix only looks for keys in ~/.ssh; pass whichever of the
  # caller's keys (same paths as above, under $HOME) exist, so `agenix -e`/`-r`
  # opens both post-quantum and classic files.
  agenixWrapped = pkgs.writeShellScriptBin "agenix" ''
    ids=()
    for key in "$HOME/.config/age/keys.txt" "$HOME/.ssh/id_ed25519"; do
      if [ -r "$key" ]; then ids+=(-i "$key"); fi
    done
    exec ${lib.getExe' agenix "agenix"} "''${ids[@]}" "$@"
  '';

  # A host must be able to decrypt every secret it uses. A server without a
  # post-quantum key yet can't, and switching to such a config would leave
  # its services without their secrets: the pre-switch check below stops the
  # switch instead, so it keeps running its current generation. Evaluation
  # (`nix flake check`, CI) only warns.
  secretFiles = map (secret: secret.file) (lib.attrValues config.age.secrets);

  # Eval-time hint, from secrets/agenix-rules.nix: is this host's key (see
  # hostKey) a recipient of each secret it uses?
  rules = import (self + "/secrets/agenix-rules.nix");
  pubKeyFile = "secrets/keys/${hostName}.pub";
  hasPubKey = builtins.pathExists (self + "/${pubKeyFile}");
  pubKey = lib.removeSuffix "\n" (builtins.readFile (self + "/${pubKeyFile}"));
  # Rules are keyed by the file's path under secrets/.
  ruleName =
    file: builtins.unsafeDiscardStringContext (lib.removePrefix "${self}/secrets/" (toString file));
  notForThisHost = lib.filter (
    file: !(hasPubKey && builtins.elem pubKey (rules.${ruleName file}.publicKeys or [ ]))
  ) secretFiles;

  howToFix =
    if hasPubKey then
      ''
        Re-encrypt them to its key (${pubKeyFile}) on slimbook:
        `cd ~/.nixos/secrets`, `EDITOR=: agenix -e <file>`, then commit${
          lib.optionalString (hostRole != "desktop") " and pull here"
        }.''
    else if hostRole == "desktop" then
      "Generate ${hostKey}, put `age-keygen -y` of it in ${pubKeyFile}, and re-encrypt."
    else
      ''
        Give it a post-quantum age key first. On ${hostName}:
          sudo install -d -m 0700 ${dirOf serverKey}
          sudo nix shell nixpkgs#age -c age-keygen -o ${serverKey}
        put `sudo nix shell nixpkgs#age -c age-keygen -y ${serverKey}` in
        ${pubKeyFile}, re-encrypt its secrets on slimbook (see TODO.md),
        commit, and pull here.'';
in
{
  environment.systemPackages = [ agenixWrapped ];
  age.identityPaths = [ hostKey ] ++ sshKeys;

  warnings = lib.optional (notForThisHost != [ ]) ''
    ${hostName} isn't a recipient of: ${lib.concatMapStringsSep ", " ruleName notForThisHost}.
    Switching to this configuration will fail (pre-switch check agenix-decrypt).
    ${howToFix}'';

  # Runs as root before every switch/boot/test, with nothing changed yet.
  # Decrypts each secret (to /dev/null) with the keys agenix will use, so it
  # also catches a key added to the rules without re-encrypting the files.
  # Bypass with NIXOS_NO_CHECK=1.
  system.preSwitchChecks.agenix-decrypt = lib.mkIf (secretFiles != [ ]) ''
    ids=()
    for id in ${lib.escapeShellArgs config.age.identityPaths}; do
      if [ -r "$id" ]; then ids+=(-i "$id"); fi
    done
    failed=()
    # An array, as shellcheck fails the build on a loop over a single literal
    # (SC2043), which is what a host with one secret would get.
    files=(${lib.escapeShellArgs secretFiles})
    for file in "''${files[@]}"; do
      if [ ''${#ids[@]} -eq 0 ] || ! ${config.age.ageBin} -d "''${ids[@]}" -- "$file" >/dev/null 2>&1; then
        failed+=("$file")
      fi
    done
    if [ ''${#failed[@]} -gt 0 ]; then
      echo "agenix: ${hostName}'s keys can't decrypt:"
      printf '  %s\n' "''${failed[@]}"
      cat <<'EOF'
    ${howToFix}
    EOF
      exit 1
    fi
  '';
}
