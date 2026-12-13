# Vendored nixpkgs change: gdm finds `plymouth` in PATH instead of a
# hard-coded store path, so it no longer drags plymouth into the closure
# when the splash is off, and when it is on gdm uses the same plymouth build
# as the boot splash (boot.plymouth.package) instead of pkgs.plymouth.
#
# Upstream version: branch gdm-plymouth-from-path in ~/dev/01_nix/nixpkgs.
# Remove this file once that lands: the --replace-fail below fails the gdm
# build when nixpkgs stops hard-coding the path.
{
  config,
  lib,
  ...
}:
{
  config = lib.mkIf (config.lfa.roles.desktop.enable && config.services.displayManager.gdm.enable) {
    nixpkgs.overlays = [
      (final: prev: {
        gdm = prev.gdm.overrideAttrs (old: {
          # nixpkgs' fix-paths.patch rewrites gdm-manager.c's `plymouth …`
          # calls to ${plymouth}/bin/plymouth; undo that. plymouth stays a
          # build input so gdm is still built with plymouth support.
          postPatch = (old.postPatch or "") + ''
            substituteInPlace daemon/gdm-manager.c \
              --replace-fail "${prev.plymouth}/bin/plymouth" "plymouth"
          '';
        });
      })
    ];

    # gdm runs `plymouth` from PATH to hand over the screen from the splash
    systemd.services.display-manager.path = lib.optional config.boot.plymouth.enable config.boot.plymouth.package;
  };
}
