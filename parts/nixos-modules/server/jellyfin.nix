{ self, ... }: let port = 8096; in {
  flake.nixosModules.jellyfin = { config, pkgs, ... }: {
    # Help transcode movies faster
    hardware.graphics.enable = true;
    hardware.graphics.extraPackages = [ pkgs.intel-media-driver ]; # for newer Intel

    services.jellyfin = {
      enable = true;
      dataDir = "/tank/appdata/jellyfin";
    };
    users.users.jellyfin.extraGroups = [ "media" ];

    systemd.services.jellyfin.after = [ "zfs-mount.service" ];
    systemd.services.jellyfin.requires = [ "zfs-mount.service" ];

    # Jellyfin has no NixOS options for these, so they're set in its network.xml on every start
    # (once Jellyfin has created it):
    #   - listen on localhost only (it's only used through nginx)
    #   - no LAN auto-discovery (UDP 7359), which points clients at port 8096 directly
    #   - trust nginx's X-Forwarded-For, so Jellyfin sees (and logs) real client IPs instead of
    #     treating everyone as 127.0.0.1, i.e. as being on the LAN
    #   - remote access stays on: with real IPs, everyone outside the LAN now counts as remote
    systemd.services.jellyfin.preStart = let
      networkXml = "${config.services.jellyfin.configDir}/network.xml";
      set = name: value: "-d '/NetworkConfiguration/${name}' -s '/NetworkConfiguration' -t elem -n ${name} -v ${value}";
      setList = name: value: "-d '/NetworkConfiguration/${name}' -s '/NetworkConfiguration' -t elem -n ${name}"
        + " -s '/NetworkConfiguration/${name}' -t elem -n string -v ${value}";
    in ''
      if [ -f ${networkXml} ]; then
        ${pkgs.xmlstarlet}/bin/xmlstarlet ed -L \
          ${setList "LocalNetworkAddresses" "127.0.0.1"} \
          ${set "AutoDiscovery" "false"} \
          ${setList "KnownProxies" "127.0.0.1"} \
          ${set "EnableRemoteAccess" "true"} \
          ${networkXml}
      fi
    '';

    # Ban IPs that keep failing Jellyfin logins (its own log has no client IP, nginx's does).
    # LAN clients are exempt (fail2ban ignoreIP; hairpinned ones arrive as 192.168.1.1).
    services.fail2ban.jails.jellyfin = {
      filter.Definition = {
        failregex = ''^<HOST> \S+ \S+ \[[^]]*\] "POST /Users/AuthenticateByName[^"]*" 401 '';
        ignoreregex = "";
      };
      settings = {
        enabled = true;
        backend = "auto";
        logpath = "/var/log/nginx/access.log";
        port = "http,https";
        maxretry = 5;
        findtime = "10m";
      };
    };

    services.nginx.virtualHosts."cinema.${self.lib.server.domain}" = {
      enableACME = true;
      forceSSL = true;
      locations."/" = {
        proxyPass = "http://127.0.0.1:${builtins.toString port}";
        proxyWebsockets = true;
        # Jellyfin-friendly extras (help streaming, seeks, large payloads)
        extraConfig = ''
          proxy_buffering off;
          client_max_body_size 0;
          proxy_read_timeout 3600s;
          proxy_send_timeout 3600s;
          send_timeout 3600s;
        '';
      };
    };
  };
}
