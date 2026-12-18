{
  lib,
  config,
  pkgs,
  self,
  ...
}:
let
  cfg = config.lfa.roles.desktop;
  # ProtonVPN WireGuard tunnel, only for qBittorrent: it adds no routes (but
  # the one to Proton's gateway, for NAT-PMP), so the rest of the system keeps
  # using the normal connection. qBittorrent is bound to this interface
  # (Settings > Advanced > Network interface), which makes the kernel send its
  # sockets out through it regardless of the routing table; if the tunnel is
  # down, qBittorrent gets no connectivity at all instead of falling back to
  # the bare connection.
  # Needs reverse-path filtering off or loose (it is loose here, for tailscale):
  # replies arrive on this interface, but the route back to their sources is
  # the default one.
  interface = "wg-proton";
  # From a WireGuard config made at account.protonvpn.com/downloads, for a P2P
  # server (Proton blocks BitTorrent on the others) with NAT-PMP on. Its
  # PrivateKey is in secrets/protonVPNPrivateKeyFile.age.
  address = "10.2.0.2/32";
  gateway = "10.2.0.1";
  peer = {
    publicKey = "QkRTXcTgRJGTjSFe/Qaa8l6hi7NbITvGFRSdhUpMvSw=";
    endpoint = "185.246.211.72:51820";
  };

  # Proton forwards one public port, picked by them, to the same port here,
  # for as long as it is renewed (NAT-PMP, lifetime 60 s). The service below
  # renews it, opens it in the firewall (chain `fwChain`, jumped to from
  # nixos-fw for this interface) and sets it as qBittorrent's listening port
  # through its Web UI, which must listen on 127.0.0.1:`webuiPort` with
  # "Bypass authentication for clients on localhost" on.
  fwChain = "proton-pf";
  webuiPort = 8080;
  iptables = config.networking.firewall.package;

  portForward = pkgs.writeShellApplication {
    name = "protonvpn-port-forward";
    runtimeInputs = [
      pkgs.libnatpmp
      iptables
      pkgs.curl
      pkgs.jq
      pkgs.gnused
      pkgs.coreutils
    ];
    text = ''
      qbt=http://127.0.0.1:${toString webuiPort}/api/v2/app
      while true; do
        # "Mapped public port 51234 protocol UDP to local port 0 lifetime 60"
        port=$(
          { natpmpc -a 1 0 udp 60 -g ${gateway} && natpmpc -a 1 0 tcp 60 -g ${gateway}; } |
            sed -n 's/^Mapped public port \([0-9]*\) protocol TCP.*/\1/p'
        ) || true
        if [ -z "$port" ]; then
          echo "NAT-PMP request to ${gateway} failed (tunnel down?), retrying"
          sleep 10
          continue
        fi

        # Also redone after the chain is emptied (it survives firewall reloads).
        if ! { iptables -w -C ${fwChain} -p tcp --dport "$port" -j ACCEPT 2>/dev/null &&
          iptables -w -C ${fwChain} -p udp --dport "$port" -j ACCEPT 2>/dev/null; }; then
          echo "Forwarded port: $port, opening it on ${interface}"
          iptables -w -F ${fwChain}
          iptables -w -A ${fwChain} -p tcp --dport "$port" -j ACCEPT
          iptables -w -A ${fwChain} -p udp --dport "$port" -j ACCEPT
        fi

        # Checked every time: qBittorrent may have been (re)started since.
        current=$(curl -sf "$qbt/preferences" | jq -r .listen_port) || current=
        if [ -n "$current" ] && [ "$current" != "$port" ]; then
          echo "Setting qBittorrent's listening port to $port (was $current)"
          curl -sf --data "json={\"listen_port\":$port}" "$qbt/setPreferences" ||
            echo "Failed to set qBittorrent's listening port"
        fi

        sleep 45
      done
    '';
  };
in
{
  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ pkgs.qbittorrent ];

    age.secrets.protonVPNPrivateKeyFile.file = self.outPath + "/secrets/protonVPNPrivateKeyFile.age";

    networking.wireguard.interfaces.${interface} = {
      ips = [ address ];
      privateKeyFile = config.age.secrets.protonVPNPrivateKeyFile.path;
      allowedIPsAsRoutes = false;
      peers = [
        (
          peer
          // {
            allowedIPs = [ "0.0.0.0/0" ];
            persistentKeepalive = 25;
          }
        )
      ];
    };
    # Only Proton's gateway, for natpmpc (which, unlike qBittorrent, isn't
    # bound to the interface).
    systemd.network.networks."40-${interface}".routes = [ { Destination = "${gateway}/32"; } ];
    networking.networkmanager.unmanaged = [ "interface-name:${interface}" ];

    # Rules go straight to ACCEPT: a jump to nixos-fw-accept from a chain that
    # outlives the reload would stop the firewall from deleting and recreating
    # that chain.
    networking.firewall.extraCommands = ''
      iptables -w -N ${fwChain} 2>/dev/null || true
      iptables -w -A nixos-fw -i ${interface} -j ${fwChain}
    '';

    systemd.services.protonvpn-port-forward = {
      description = "ProtonVPN port forwarding (NAT-PMP) for qBittorrent";
      wantedBy = [ "multi-user.target" ];
      after = [
        "firewall.service"
        "systemd-networkd.service"
      ];
      serviceConfig = {
        ExecStart = lib.getExe portForward;
        ExecStopPost = "-${lib.getExe' iptables "iptables"} -w -F ${fwChain}";
        Restart = "always";
        RestartSec = 10;
        ProtectHome = true;
        ProtectSystem = "full";
        PrivateTmp = true;
        NoNewPrivileges = true;
      };
    };
  };
}
