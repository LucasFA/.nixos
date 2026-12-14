# Vendored nixpkgs change: gdm and lightdm find `plymouth` in PATH instead
# of a hard-coded store path, so they no longer drag plymouth into the
# closure when the splash is off, and when it is on they use the same
# plymouth build as the boot splash (boot.plymouth.package) instead of
# pkgs.plymouth.
#
# Upstream version: branch dm-plymouth-from-path in ~/dev/01_nix/nixpkgs.
# Remove this file once that lands: the --replace-fail below fails the
# build when nixpkgs stops hard-coding the path.
{
  config,
  lib,
  ...
}:
let
  gdm = config.services.displayManager.gdm.enable;
  lightdm = config.services.xserver.displayManager.lightdm.enable;
in
{
  config = lib.mkIf config.lfa.roles.desktop.enable (
    lib.mkMerge [
      (lib.mkIf gdm {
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
      })
      (lib.mkIf lightdm {
        nixpkgs.overlays = [
          (final: prev: {
            lightdm = prev.lightdm.overrideAttrs (old: {
              # Same for lightdm's fix-paths.patch (src/plymouth.c).
              postPatch = (old.postPatch or "") + ''
                substituteInPlace src/plymouth.c \
                  --replace-fail "${prev.plymouth}/bin/plymouth %s" "plymouth %s"
              '';
            });
          })
        ];
      })
      (lib.mkIf (gdm || lightdm) {
        # The display manager runs `plymouth` from PATH to hand over the
        # screen from the splash.
        systemd.services.display-manager.path = lib.optional config.boot.plymouth.enable config.boot.plymouth.package;
      })
    ]
  );
}
