Technical debt:

- [ ] remove the Steam NVIDIA wake-up (`extraPreBwrapCmds` in
      `modules/roles/desktop/gaming.nix`, added 2026-11-25)
      Workaround for https://github.com/ValveSoftware/steam-for-linux/issues/13893
      (SteamRT3 client, `updater built Nov 13 2026`): launched from the desktop
      entry (NVIDIA offload env) while the dGPU is runtime-suspended, Steam exits
      with "Steam is already running" and never opens a window.
      Remove once the issue is fixed. Check: let the dGPU suspend
      (`cat /sys/bus/pci/devices/0000:01:00.0/power/runtime_status` → `suspended`),
      launch Steam from GNOME without the workaround.

- [ ] clean up the old restic htpasswd symlinks once a server is up again
      (`modules/restic/server.nix`, changed 2026-10-24 in 366994b)
      The secret moved from `/mnt/pool/backups.htpasswd` to agenix's default
      `/run/agenix/restic/htpasswd`. After `nixos-rebuild switch` on server-node804
      (server-nuc1 imports the module too, where /mnt/pool is just the root fs):
      - `systemctl status restic-rest-server`, and check that a client still
        authenticates (e.g. `restic-nuc1 snapshots` on slimbook)
      - `rm /mnt/pool/backups.htpasswd` (the stale link, physically on /mnt/disk_1)
      - a second link may be hidden on the root fs under the pool mountpoint:
        `mkdir /tmp/rootfs && mount --bind / /tmp/rootfs`, remove
        `/tmp/rootfs/mnt/pool/backups.htpasswd`, then `umount /tmp/rootfs`

- [ ] finish moving the agenix secrets to post-quantum age keys
      (started 2026-12-17; see the comments in `secrets/agenix-rules.nix`)
      Done: slimbook's key (`~/.config/age/keys.txt`, public half
      `secrets/keys/slimbook.pub`, copy in Bitwarden) is the only recipient of
      claude-oauth-token, gh-token and wireless.conf. age can't mix
      post-quantum and SSH recipients in one file, so the rest wait for the
      servers:
      - once a server is up again (nuc1, node804): generate a root-only key on
        it, `install -d -m 0700 /var/lib/agenix && age-keygen -o
        /var/lib/agenix/host.key` (mode 0400), copy `age-keygen -y` of it to
        `secrets/keys/<server>.pub`, and add `/var/lib/agenix/host.key` to
        `age.identityPaths` for servers (`modules/core/agenix/default.nix`)
      - with both servers' keys in: point restic/*, gmailAddress and
        protonVPNPrivateKeyFile at slimbook-pq plus the servers' keys,
        `agenix -r` on slimbook, switch slimbook and both servers, check
        `systemctl status restic-rest-server` and `restic-nuc1 snapshots`
      - then drop the SSH keys: the ssh-ed25519 entries in
        `secrets/agenix-rules.nix` (incl. the Bitwarden one) and
        `~/.ssh/id_ed25519` / `/etc/ssh/ssh_host_ed25519_key` from
        `age.identityPaths` and the agenix wrapper. The ed25519 sshd host key
        then stays only for ssh (see the comment in
        `modules/core/hardening.nix`).

- [ ] rotate the secret values after the post-quantum move
      The old SSH-encrypted copies stay in git history (and on every remote
      and clone), readable by a future quantum computer, so re-encrypting
      alone doesn't protect them. Replace the values themselves:
      - claude-oauth-token: new `claude setup-token`, revoke the old one
      - gh-token: new fine-grained token, delete the old one on GitHub
      - restic: rest-server htpasswd and Backblaze application key; the repo
        passwordFile only with `restic key add` / `restic key remove` per repo
      - protonVPN private key, wireless.conf (if still used)
