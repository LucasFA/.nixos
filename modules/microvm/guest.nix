{
  config,
  lib,
  pkgs,
  inputs,
  self,
  shared,
  ...
}:
# Guest side of the agent microVMs: one system, evaluated once and booted by
# every VM. `shared` comes from ./default.nix. What differs per VM is set
# there, in mkRunner: devices on the runner, and hostname and address on the
# kernel command line (vmKernelParams). The workspace differs per start, and
# comes from the "meta" share.
let
  home = "/home/lucasfa";
  hostSecrets = "/run/host-secrets";
  meta = "/run/host-meta";
  extraTags = map (i: "extra${toString i}") (lib.range 1 shared.extraDirs);

  # Log in with the shared token from the host instead of per-VM OAuth.
  # Passed as a file descriptor rather than CLAUDE_CODE_OAUTH_TOKEN, so the
  # token isn't in the environment of the commands claude runs (where an
  # `env` dump could leak it). Not CLAUDE_CODE_SUBPROCESS_ENV_SCRUB: that
  # forces the permission mode to default, overriding bypassPermissions below.
  claude = pkgs.writeShellScriptBin "claude" ''
    if [ -r ${hostSecrets}/claude-oauth-token ]; then
      exec 3<${hostSecrets}/claude-oauth-token
      export CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR=3
    fi
    exec ${lib.getExe pkgs.claude-code} "$@"
  '';

  # gh with the host's fine-grained token (secrets/gh-token.age, if there is
  # one), read at each run. Set only for gh, not exported by the shell, for
  # the same reason as above. gh's git credential helper is off (see
  # home-manager below), so git itself still has no credentials.
  gh = pkgs.symlinkJoin {
    name = "gh-vm-token";
    # The first path wins: this bin/gh over gh's own; the rest (completions,
    # man pages) is gh's.
    paths = [
      (pkgs.writeShellScriptBin "gh" ''
        if [ -z "''${GH_TOKEN-}" ] && [ -s ${hostSecrets}/gh-token ]; then
          GH_TOKEN=$(< ${hostSecrets}/gh-token)
          export GH_TOKEN
        fi
        exec ${lib.getExe pkgs.gh} "$@"
      '')
      pkgs.gh
    ];
    meta.mainProgram = "gh";
  };

  claudeMd = ''
    # This machine: an isolated NixOS microVM

    You run inside a disposable microVM on the user's laptop. Only the
    workspace (the directory you were started in) is shared with the host
    (it is the user's real checkout, live), plus any extra directories the
    user added with `vm --with`: those are listed in ${meta}/extras
    ("rw PATH" or "ro PATH" per line) and mounted at the same paths. There
    are no git credentials; the user pushes from
    the host. `gh` may have a read-only GitHub token (`gh auth status`
    tells): use it to read PRs and issues (`gh pr view`, `gh pr diff`),
    not to push or post. You have internet access, but no access to the LAN, the
    tailnet or the host. There is no sudo.

    `pip install`, `npm install -g`, `apt` and similar installers do not
    work. Get tools from nixpkgs instead. Nix here is a client of the
    host's Nix daemon, so everything lands in the host's store and persists:

    - One-off: `nix run nixpkgs#<attr> -- <args>`
    - Several: `nix shell nixpkgs#<attr> nixpkgs#<attr> -c <command>`
    - Python modules:
      `nix shell --impure --expr 'with import <nixpkgs> {}; python3.withPackages (ps: [ ps.<module> ])' -c python3`
    - Projects with a `flake.nix`: `nix develop -c <command>`

    `nixpkgs` is pinned to the host's nixpkgs. Attribute names can differ
    from command names (`pdftotext` is in `poppler-utils`).

    Don't run `nix-collect-garbage` / `nix store gc`: it is the host's
    store, and the host collects garbage on its own schedule.
  '';
in
{
  imports = [
    ../core/base.nix
    # ssh/sshd algorithms and host key types; hostKeys are re-pointed below.
    ../core/hardening.nix
    inputs.home-manager.nixosModules.home-manager
  ];

  system.stateVersion = "26.05";

  # Same kernel as the host (slimbook: linuxPackages_latest).
  boot.kernelPackages = shared.kernelPackages;

  microvm = {
    hypervisor = "cloud-hypervisor";
    # vcpu, mem and the vsock CID (for systemd-notify readiness towards the
    # host's microvm@ unit) are set per VM, in mkRunner.
    # Free page reporting: memory the guest frees goes back to the host, so
    # `mem` is a ceiling rather than a reservation.
    balloon = true;

    # Placeholders: mkRunner sets each VM's tap and MAC.
    interfaces = [
      {
        type = "tap";
        id = "vm-template";
        mac = "02:00:00:00:53:00";
      }
    ];

    # Relative sources are in the VM's state dir on the host, where virtiofsd
    # runs; ./default.nix links them to that VM's directories. The trailing
    # slash makes virtiofsd follow the link, which it refuses as the shared
    # dir itself.
    shares =
      map
        (
          share:
          {
            proto = "virtiofs";
            # The default is derived from the hostname, which is set at boot.
            socket = "virtiofs-${share.tag}.sock";
          }
          // share
        )
        (
          [
            {
              tag = "ro-store";
              source = "/nix/store";
              mountPoint = "/nix/.ro-store";
              # Enforced by virtiofsd on the host, so even root in the VM can't
              # remount it writable and tamper with the host's store.
              readOnly = true;
              # Store files never change, so let the guest keep them (and their
              # metadata) cached; with "auto" every open drops a file's cached
              # pages and reads it from the host again. New paths still show up
              # at once (misses aren't cached), and so do paths the host deletes:
              # virtiofsd refers to files by handle, which then fails and makes
              # the guest look the path up again.
              cache = "always";
            }
            {
              tag = "workspace";
              source = "workspace/";
              # Not mounted here: the workspace goes at the same path as on the
              # host, which is only known at boot (see workspace-mount below).
              mountPoint = "/mnt/workspace";
            }
            {
              # Written by the host's microvm-prepare-<name> before each
              # start: `workspace` holds the workspace's path.
              tag = "meta";
              source = "meta";
              mountPoint = meta;
              readOnly = true;
            }
            {
              tag = "claude";
              source = "claude/";
              mountPoint = "${home}/.claude";
            }
            {
              tag = "ssh-host-keys";
              source = "ssh-host-keys";
              mountPoint = "/etc/ssh/host-keys";
              readOnly = true;
            }
            {
              tag = "host-secrets";
              source = shared.secretsDir;
              mountPoint = hostSecrets;
              readOnly = true;
            }
          ]
          # Slots for `vm --with DIR`, linked like the workspace. Read-write on
          # the host side; a --with-ro one is mounted read-only in here.
          ++ map (tag: {
            inherit tag;
            source = "${tag}/";
            mountPoint = "/mnt/${tag}";
          }) extraTags
        );
    # No volumes: the VM is stateless; everything that persists is a share.
  };
  fileSystems = lib.genAttrs (map (tag: "/mnt/${tag}") ([ "workspace" ] ++ extraTags)) (_: {
    options = [ "noauto" ];
  });

  # The workspace (and `vm --with` directories) at the same path as on the
  # host, which changes from one start to the next, so it can't be on the
  # kernel command line (fixed in the runner) or in fileSystems. Before sshd,
  # so `vm` lands in it.
  systemd.services.workspace-mount = {
    description = "Mount the workspace at its host path";
    wantedBy = [ "multi-user.target" ];
    before = [ "sshd.service" ];
    unitConfig.RequiresMountsFor = meta;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    path = [ pkgs.util-linux ];
    script = ''
      dir=$(cat ${meta}/workspace)
      # Empty: an ephemeral VM, without a workspace.
      if [ -n "$dir" ]; then
        mkdir -p "$dir"
        mount -t virtiofs workspace "$dir"
      fi
      # Line i is "rw PATH" or "ro PATH", for share extra<i>. A read-only one
      # is only read-only in here, but nobody in the VM can remount it.
      [ -e ${meta}/extras ] || exit 0
      i=0
      while IFS= read -r line; do
        i=$((i + 1))
        mode=''${line%% *}
        dir=''${line#* }
        mkdir -p "$dir"
        mount -t virtiofs -o "$mode" "extra$i" "$dir"
      done < ${meta}/extras
    '';
  };

  ################## nix: client of the host's daemon ##################
  # /nix/store is the host's (read-only share). Builds and downloads are done
  # by the host's nix-daemon, reached over vsock (see ./default.nix), so
  # results land in the host store and show up here immediately.
  systemd.services.nix-daemon.enable = false;
  systemd.sockets.nix-daemon.enable = false;
  systemd.sockets.host-nix-daemon = {
    description = "Host nix-daemon (via vsock)";
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = "/nix/var/nix/daemon-socket/socket";
      SocketMode = "0666";
      Accept = true;
    };
  };
  systemd.services."host-nix-daemon@" = {
    description = "Host nix-daemon connection (via vsock)";
    serviceConfig = {
      ExecStart = "${lib.getExe pkgs.socat} STDIO VSOCK-CONNECT:2:${toString shared.nixDaemonVsockPort}";
      StandardInput = "socket";
      DynamicUser = true;
    };
  };
  # Fail loudly rather than silently falling back to a local chroot store.
  nix.settings.store = "daemon";
  # There is no local store DB to register the closure in.
  microvm.registerClosure = false;

  # Same nixpkgs as the host, so `nix run nixpkgs#...` shares store paths with it
  # and needs no registry download.
  nix.registry.nixpkgs.flake = inputs.nixpkgs;
  nix.nixPath = [ "nixpkgs=${inputs.nixpkgs}" ];

  ################## networking ##################
  # Both from the kernel command line: the hostname via systemd.hostname=, and
  # the address, gateway and DNS via systemd-network-generator's ifname=, ip=
  # and nameserver=. An empty hostName also keeps the initrd the same for
  # every VM.
  networking.hostName = "";
  networking.useNetworkd = true;
  networking.useDHCP = false;
  networking.enableIPv6 = false;
  services.resolved.enable = true;
  # NixOS only enables it in a systemd initrd.
  systemd.additionalUpstreamSystemUnits = [ "systemd-network-generator.service" ];
  systemd.services.systemd-network-generator.wantedBy = [ "sysinit.target" ];

  services.openssh = {
    enable = true;
    # hardening.nix's host keys, but in the read-only share: generated on the
    # host by microvm-prepare-<name>, which pins the first one.
    hostKeys = map (
      k: k // { path = "/etc/ssh/host-keys/${baseNameOf k.path}"; }
    ) config.lfa.hardening.sshHostKeys;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };

  ################## user ##################
  users.mutableUsers = false;
  # Deliberately no root/wheel login: the agent gets no root. The VM is
  # rebuilt from the host, so there is nothing to be locked out of.
  users.allowNoPasswordLogin = true;
  # Nobody here may use it anyway; don't ship the setuid binary.
  security.sudo.enable = false;
  users.users.lucasfa = {
    isNormalUser = true;
    # Same uid/gid as on the host, so files in the shares have the right owner.
    uid = 1000;
    group = "users";
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA8s/0c98/d6Q6SkPTzKS0S7lm26uIywus/YNXKs3Ayp" # Slimbook lucasfa
    ];
  };

  home-manager = {
    useGlobalPkgs = true;
    # Install into /etc/profiles instead of via nix-env.
    useUserPackages = true;
    extraSpecialArgs = {
      inherit self;
      hostRole = "microvm";
    };
    users.lucasfa = {
      imports = [ ./home.nix ];
      programs.gh = {
        package = gh;
        # Pushing is for the host: git must not get the token through gh.
        gitCredentialHelper.enable = lib.mkForce false;
      };
    };
  };

  # A plain `ssh <vm>` starts in the workspace (`vm` cds on its own).
  programs.fish.loginShellInit = ''
    if test "$PWD" = "$HOME"; and test -s ${meta}/workspace
      cd (cat ${meta}/workspace)
    end
  '';

  # fish turns this on for its completions. With no persistent /var/cache,
  # mandb.service would copy every man page into RAM and index them again on
  # each start. `man` works without it; only `man -k`/apropos needs it.
  documentation.man.cache = {
    enable = false;
    generateAtRuntime = false;
  };

  ################## tools ##################
  # Anything else: `nix shell nixpkgs#...` (see claudeMd).
  environment.systemPackages = [ claude ];

  # Keep claude's per-VM state (history, seeded .claude.json) in the persistent share.
  environment.sessionVariables.CLAUDE_CONFIG_DIR = "${home}/.claude";
  # Same for every VM. Unlike the host's (modules/roles/desktop/claude.nix):
  # the VM itself is the sandbox, so no bubblewrap and no permission prompts.
  environment.etc."claude-code/managed-settings.json".text = builtins.toJSON {
    inherit claudeMd;
    # No session-quality survey, no saved /feedback drafts.
    feedbackSurveyRate = 0;
    feedbackDrafts = "off";
    sandbox.enabled = false;
    permissions.defaultMode = "bypassPermissions";
    skipDangerousModePermissionPrompt = true;
  };
}
