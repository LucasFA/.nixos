{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
let
  user = config.users.users.lucasfa;
  # Personal post-quantum age key (public half: secrets/keys/<host>.pub).
  # Unencrypted, so activation can decrypt with it unattended.
  ageKey = "${user.home}/.config/age/keys.txt";
  # Classic SSH key, until every secret is post-quantum (see TODO.md).
  sshKey = "${user.home}/.ssh/id_ed25519";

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
in
{
  environment.systemPackages = [ agenixWrapped ];
  age.identityPaths = lib.optional (config.lfa.hostRole == "desktop") ageKey ++ [
    #"/home/lucasfa/.ssh/id_ed25519_lucasfa"
    sshKey
    "/etc/ssh/ssh_host_ed25519_key"
  ];
}
