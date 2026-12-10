{
  config,
  lib,
  ...
}:
let
  cfg = config.lfa.roles.desktop;
in
{
  config = lib.mkIf cfg.enable {
    # Enable sound with pipewire.
    security.rtkit.enable = true;
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      alsa.support32Bit = true;
      pulse.enable = true;
      extraConfig.pipewire-pulse."10-switch-on-connect" = {
        "pulse.cmd" = [
          {
            cmd = "load-module";
            args = "module-switch-on-connect";
          }
        ];
      };
      # After suspend/resume, BT headphones (MDR-1000X) stopped following the
      # system volume: AVRCP absolute volume isn't re-established on reconnect,
      # so volume changes went to a dead hardware control. Use software volume.
      wireplumber.extraConfig."51-bluez-no-hw-volume" = {
        "monitor.bluez.properties" = {
          "bluez5.enable-hw-volume" = false;
        };
      };
      # If you want to use JACK applications, uncomment this
      #jack.enable = true;

      # use the example session manager (no others are packaged yet so this is enabled by default,
      # no need to redefine it in your config for now)
      #media-session.enable = true;
      #    extraConfig.pipewire = {
      #      "10-quantum-size" = {
      #        "context.properties" = {
      #          "default.clock.min-quantum" = 1024;
      #        };
      #      };
      #    };
    };
  };
}
