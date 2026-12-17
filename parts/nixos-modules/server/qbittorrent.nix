{ inputs, self, ... }: {
  flake.nixosModules.qbittorrent = { config, pkgs, lib, ... }: let
    webuiPort = 6969;
    peerPort = 51413;
    lanCidr = "192.168.1.0/24";
    # Home VPN clients (wireguard.nix). They reach the web UI at 192.168.1.2:6969 directly, which
    # doesn't loop through the router like our domain names do, so they arrive from this subnet.
    homeVpnCidr = "10.100.0.0/24";
    defaultDir = "${self.lib.server.paths.media}/default";

    qbUser = "qbittorrent";
    qbGroup = "qbittorrent";

    qbStateDir = "/var/lib/qBittorrent";
    qbConfDir = "${qbStateDir}/qBittorrent/config";
    qbConfPath = "${qbConfDir}/qBittorrent.conf";


    qbConfTemplate = pkgs.writeText "qBittorrent.conf.template" ''
      [LegalNotice]
      Accepted=true

      [BitTorrent]
      Session\DefaultSavePath=${defaultDir}
      Session\Interface=wg0
      Session\InterfaceName=wg0
      Session\Port=${toString peerPort}
      Session\TempPathEnabled=true
      Session\TempPath=${defaultDir}

      [Preferences]
      WebUI\Username=pgattic
      WebUI\Password_PBKDF2=@QB_WEBUI_PBKDF2@
      Connection\PortRangeMin=${toString peerPort}
    '';
  in {
    imports = [
      inputs.vpn-confinement.nixosModules.default
    ];

    # Diagnostic tools
    environment.systemPackages = [
      pkgs.wireguard-tools
      pkgs.iproute2
      pkgs.tcpdump
    ];

    users.groups.media = {};
    users.users.qbittorrent.extraGroups = [ "media" ];
    users.users.pgattic.extraGroups = [ "media" ];

    vpnNamespaces."wg" = {
      enable = true;
      wireguardConfigFile = config.age.secrets.mullvad-wg.path;
      allowedIngress = [ lanCidr homeVpnCidr ]; # also routes replies to them back out of the namespace
      portMappings = [
        { from = webuiPort; to = webuiPort; protocol = "tcp"; }
        { from = peerPort; to = peerPort; protocol = "both"; }
      ];
    };
    # Mullvad WireGuard config (with its private key); wg.service runs as root
    age.secrets.mullvad-wg = {
      file = ../../../secrets/mullvad-wg.age;
      owner = "root"; group = "root"; mode = "0400";
    };

    services.qbittorrent = {
      enable = true;
      webuiPort = webuiPort;
      serverConfig = lib.mkForce {}; # I override the config
    };

    systemd.services.qbittorrent = {
      vpnConfinement = {
        enable = true;
        vpnNamespace = "wg";
      };

      preStart = lib.mkAfter ''
        install -d -m 0750 -o ${qbUser} -g ${qbGroup} ${qbConfDir}

        cp ${qbConfTemplate} ${qbConfPath}
        chown ${qbUser}:${qbGroup} ${qbConfPath}
        chmod 0640 ${qbConfPath}

        secret="$(cat ${config.age.secrets.qbittorrent-pass.path})"
        esc="$(printf '%s' "$secret" | ${pkgs.gnused}/bin/sed -e 's/[\/&]/\\&/g')"
        ${pkgs.gnused}/bin/sed -i "s/@QB_WEBUI_PBKDF2@/$esc/g" ${qbConfPath}
      '';

      serviceConfig = {
        InaccessiblePaths = lib.mkForce [ # Fixes service start race condition
          "-/run/nscd"
          "-/run/resolvconf"
        ];
        UMask = "0002";
        # NoNewPrivileges = true;
        # PrivateTmp = true;
        # ProtectHome = true;
        # ProtectSystem = "strict";
        # ReadWritePaths = [ defaultDir qbStateDir ];
      };
    };

    # Ensure access to download directory
    systemd.tmpfiles.rules = [
      # media root — group controlled, not qbittorrent owned
      "z ${self.lib.server.paths.media} 2775 root media - -"

      # default download dir writable by qbittorrent
      "z ${defaultDir} 2775 ${qbUser} media - -"
    ];

    networking.firewall.extraInputRules = ''
      ip saddr { ${lanCidr}, ${homeVpnCidr} } tcp dport ${toString webuiPort} accept
    '';
  };
}
