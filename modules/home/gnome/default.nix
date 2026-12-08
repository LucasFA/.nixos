{
  config,
  lib,
  pkgs,
  ...
}:
{
  imports = [ ./dconf.nix ];

  config = lib.mkIf config.lfa.home.gnome.enable {
    services.kdeconnect = {
      package = pkgs.gnomeExtensions.gsconnect;
      indicator = true;
    };

    home.packages = with pkgs; [
      gnomeExtensions.caffeine # enabled in dconf.nix (caffeine@patapon.info)
      # gnomeExtensions.hide-top-bar
    ];
  };
}
