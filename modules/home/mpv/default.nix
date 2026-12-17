{
  config,
  lib,
  pkgs,
  ...
}:
{
  config = lib.mkIf config.lfa.home.mpv.enable {
    home.file.mpv = {
      source = ./mpv.conf;
      target = "${config.xdg.configHome}/mpv/mpv.conf";
    };

    programs = {
      mpv = {
        enable = true;
        # Keep mpv off the NVIDIA dGPU (it otherwise showed up in nvidia-smi
        # as C+G, ~570 MiB): libplacebo's Vulkan picks the discrete GPU when
        # it sees one, so only expose Intel's Vulkan driver. The CUDA (C)
        # half came from hwdec=auto trying nvdec; mpv.conf pins vaapi.
        extraMakeWrapperArgs = [
          "--set"
          "VK_DRIVER_FILES"
          "/run/opengl-driver/share/vulkan/icd.d/intel_icd.x86_64.json"
        ];
        scripts = with pkgs.mpvScripts; [
          mpv-cheatsheet-ng
          uosc # Nicer UI
          thumbfast
        ];
      };
    };
  };
}
