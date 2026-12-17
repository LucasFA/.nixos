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

- [ ] give each server a post-quantum age key before its next switch
      (since 2026-12-17 every secret is encrypted only to post-quantum age
      keys; see `secrets/agenix-rules.nix`)
      Until a server has one, building its config warns ("isn't a
      recipient"), and switching to it fails in the pre-switch check
      `agenix-decrypt` (`modules/core/agenix`) before anything changes, so the
      server keeps its current generation.
      Once a server is up again (nuc1, node804):
      - on the server: `sudo install -d -m 0700 /var/lib/agenix`,
        `sudo nix shell nixpkgs#age -c age-keygen -o /var/lib/agenix/host.key`
      - on slimbook: `ssh <server> sudo nix shell nixpkgs#age -c age-keygen -y
        /var/lib/agenix/host.key > ~/.nixos/secrets/keys/<server>.pub`; the
        rules then add it to the shared secrets' recipients by themselves
      - re-encrypt those on slimbook (`cd ~/.nixos/secrets`, then
        `EDITOR=: agenix -e <file>` for restic/* and the other shared ones, or
        `agenix -r`), commit, push. The pre-switch check decrypts the real
        files, so it also catches a key added without re-encrypting.
      - on the server: pull, `nh os switch`, check `systemctl status
        restic-rest-server` and `restic-nuc1 snapshots` (from slimbook)
      - when both are done: drop the SSH keys from `age.identityPaths` and the
        agenix wrapper (`modules/core/agenix`) and `ageTextconv`
        (`modules/home/git.nix`; it then can't decrypt old history, which is
        fine). The ed25519 sshd host key then stays only for ssh (see the
        comment in `modules/core/hardening.nix`).

- [ ] rotate the secret values after the post-quantum move
      The old SSH-encrypted copies stay in git history of the public GitHub
      repo (and every clone), readable if X25519/Ed25519 fall (December 2026
      advisories suggest a classical attack may exist), so re-encrypting
      alone doesn't protect them. Replace the values themselves:
      - [x] claude-oauth-token, gh-token (2026-12-17)
      - [x] Backblaze application key (restic/backblazeCredentials, 2026-12-17)
      - [ ] check the old Backblaze application key is deleted (not just a new
        one created): its credentials are in the public history too
      - [ ] restic repository password (`restic/passwordFile`). One password
        for every repo: the B2 one (`s3:…/lucasfa-backups`, backed up from
        slimbook, so no server needed) and the nuc1 ones
        (`rest:https://restic.lucasfa.com/lucasfa/…`, need the server). Either
        give B2 its own secret (e.g. `restic/b2PasswordFile` in
        `modules/restic/client.nix`) and rotate it now, or rotate all repos
        together once nuc1 is up. Per repo: `restic key add
        --new-password-file <new>`, update the secret, switch, check a backup,
        then `restic key list` / `restic key remove <old id>`.
        That only changes the password: the repo's master key (which encrypts
        the data) stays. Enough as long as nobody copied the repo while the
        old password's key file was in it (`keys/`). For a new master key:
        `restic init --from-repo <old> --copy-chunker-params` a new repo with
        the new password (keeps deduplication between the two), `restic copy
        --from-repo <old>` (re-encrypts everything; B2 egress + upload),
        switch the jobs to it, delete the old repo.
      - [ ] rest-server htpasswd (`restic/htpasswd`), once nuc1/node804 are up
      - protonVPN private key, wireless.conf (if still used)
