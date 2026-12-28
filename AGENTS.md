# AGENTS.md

## What this repo is
A NixOS + home-manager **flake** that configures four hosts: `slimbook` (desktop, unstable), `server-nuc1`, `server-hp-omen`, `server-node804` (servers on `nixos-26.11`). Each host's directory, role and extra modules are in the `hosts` attrset in `flake.nix`.

## Build / verify commands
- `nix fmt` — format everything (treefmt, uses `nixfmt` + `shellcheck`; config in `modules/treefmt/default.nix`)
- `nix flake check` — formatting check, plus evaluating every `nixosConfigurations` host
- `sudo nixos-rebuild switch --flake .#<host>` — apply config for a host (e.g. `.#slimbook`, `.#server-nuc1`)
- `nixos-rebuild build --flake . && nvd diff /run/current-system result` — build without switching and show what would change

## Architecture / layout
- `flake.nix` — entrypoint; defines `nixosConfigurations` and wires `nixos-hardware`, `srvos`, `lanzaboote`, `agenix`, `home-manager`, `autofirma-nix`, `microvm`, `treefmt-nix`
- `hosts/<name>/default.nix` — per-host entrypoint; imports `hardware-configuration.nix` and `./configuration.nix` plus shared modules
- `hosts/<name>/home.nix` — per-host home-manager entrypoint; imports `modules/home/` and applies a `profiles.${hostRole}` (see `modules/home/profiles.nix`)
- `modules/core/` — shared base (user, nixpkgs, agenix, hardening, services) — imported by every host
- `modules/core/base.nix` — machine-agnostic subset (shell, CLI tools, nix settings, locale); also imported by the microVM guests, so keep host/hardware-specific things out of it
- `modules/microvm/` — coding-agent microVMs (microvm.nix, cloud-hypervisor) on slimbook: a pool of `lfa.microvm.instances` identical VMs `agent1`…`agentN`; `vm` (script in `vm.sh`), and the host `claude` wrapper (real one: `claude-host`), in any dir under `~` starts a free one with that dir as workspace (mounted at the same path) or reuses the running one whose workspace contains it. `default.nix` = host side (bridge `microbr` 192.168.83.0/24, NAT, mangle-table block of LAN/tailnet/host), `guest.nix` = the guest system, evaluated once and shared by every VM (per-VM tap/MAC/CID/vcpu/mem go on the runner, hostname/IP on the kernel command line; see `mkRunner`). The workspace is chosen per start: `vm` writes `/run/lfa-microvm/<name>.request`, root `microvm-prepare-<name>` (which also keeps the VM's SSH host key) validates it (realpath, strictly under `~`), re-points `/var/lib/microvms/<name>/workspace` and writes the path to the read-only `meta` share, which the guest's `workspace-mount` mounts. `vm --with DIR` / `--with-ro DIR` adds further lines to the request; they go through fixed virtiofs slots `extra1`…`extraN` (`lfa.microvm.extraDirs`, unused ones → `empty`), listed in `meta/extras` and mounted at their host paths (ro is enforced only in the guest, which has no root). Host store shared read-only; guests have no local store and use the host nix-daemon over vsock (port 5000 → `/var/lib/microvms/<name>/notify.vsock_5000` → `systemd-socket-proxyd` as untrusted user `microvm-nix`); claude state shared by all VMs in `~/vms/claude`
- `modules/roles/{desktop,server}/` — role-specific nixos config, toggled via `lfa.hostRole` (enum `desktop`|`server`, default `desktop`)
- `modules/home/` — shared home-manager modules (`gnome`, `vscode`, `zed`, `mpv`, `mangohud`, `opencode`, `git`, `devtools`)
- `secrets/` — agenix-encrypted secrets + `agenix-rules.nix` declaring them (agenix recipients)

## Conventions / gotchas
- `hostRole` is passed via `specialArgs` in `flake.nix` and propagated to home-manager as `extraSpecialArgs`. Always read it from args, not `config`.
- `lfa.hostRole` switches the per-host role config; servers use `nixos-stable`, desktop uses unstable — channels differ between hosts, do not assume parity.
- `nixpkgs.config.allowUnfree` is **not** set globally; an `allowUnfreePredicate` allowlist exists in `modules/core/nixpkgs.nix`. New unfree packages need to be added there.
- Custom overlay: `lucasfa-nur` provides `qc71_slimbook_laptop` kernel module used by `hosts/slimbook-hero/hardware/default.nix`.
- Locale: `en_US.UTF-8` default, but `LC_*` overridden to `es_ES.UTF-8`. TZ forced to `Atlantic/Canary` with `mkOverride 900`.
- Default shell is `fish`; `bash` auto-execs into fish for interactive sessions (`modules/core/base.nix`).
- `programs.command-not-found` is disabled; `programs.nh` is enabled with `/home/lucasfa/.nixos` as the flake path.
- `result` symlink at repo root is gitignored (build artifact).
- Slimbook-only: `qc71_laptop` kernel module, NVIDIA prime, `ddcutil` for HDMI, LUKS+TPM2, lanzaboote (secure boot).
- `server-hp-omen` has `users.allowNoPasswordLogin = true` — comment warns this **requires** tailscale to avoid lockout.

## Secrets
Managed with **agenix**. To add one:
1. Add an entry to `secrets/agenix-rules.nix`
2. Create the file with `agenix -e <name>` (writes `secrets/<name>.age`)
3. Reference it via `age.secrets.<name>.file = ./secrets/<name>.age;`
See `secrets/README.md` for the full pattern.

Recipients are post-quantum age keys only (public halves in
`secrets/keys/<host>.pub`, picked up by the rules when present; on slimbook
the private key is `~/.config/age/keys.txt`, on servers
`/var/lib/agenix/host.key`). A host that can't decrypt one of its secrets
gets an eval warning, and switching to it fails in the `agenix-decrypt`
pre-switch check (`modules/core/agenix`): expected for servers without a key
yet (see `TODO.md`). `agenix` is wrapped (`modules/core/agenix`) to pass both kinds of
key with `-i`. `git diff`/`show` print only a summary of `.age` files (see
`ageTextconv` in `modules/home/git.nix`); `git sdiff`/`sshow`/`slog` decrypt.

## Things an agent would miss
- The `server-*` machines are **usually powered off** (and currently are). Their configs can still be evaluated/built locally, but anything that needs a running server (`switch`, `systemctl`, ssh, restic clients against them) has to wait; record it in `TODO.md` ("once a server is up again") rather than treating it as blocked work.
- There is **no live host** in `nixosConfigurations` — only a commented-out `live` block in `flake.nix` and `hosts/live/`, which imports modules that no longer exist; don't try to build `.#live`.
- `homeConfigurations` is empty; home-manager is always wired through `nixosSystem`.
- No tests, no test runner, no pre-commit hooks. Verification = `nix flake check` (formatting + host evaluation) + `nixos-rebuild` (build).
- The repo has no `[host]/result` flake outputs beyond nixos configs, formatter, and the formatting check.
- `.github/workflows/update.yml` only updates `flake.lock` (manual trigger only; schedule is commented out).
