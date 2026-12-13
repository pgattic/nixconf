{ self, ... }: let
  port = 8096;
  host = "cinema.${self.lib.server.domain}";
in {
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

    # Jellyfin has no NixOS options for these, so they're set in its XML config on every start
    # (once Jellyfin has created the files):
    #   - listen on localhost only (it's only used through nginx)
    #   - no LAN auto-discovery (UDP 7359), which points clients at port 8096 directly
    #   - trust nginx's X-Forwarded-For, so Jellyfin sees (and logs) real client IPs instead of
    #     treating everyone as 127.0.0.1, i.e. as being on the LAN
    #   - remote access stays on: with real IPs, everyone outside the LAN now counts as remote
    #   - a "Sign in with Kanidm" button on the login page (Jellyfin renders the login disclaimer
    #     as HTML), so the disclaimer field in Dashboard -> Branding is overwritten on start
    systemd.services.jellyfin.preStart = let
      networkXml = "${config.services.jellyfin.configDir}/network.xml";
      brandingXml = "${config.services.jellyfin.configDir}/branding.xml";
      set = name: value: "-d '/NetworkConfiguration/${name}' -s '/NetworkConfiguration' -t elem -n ${name} -v ${value}";
      setList = name: value: "-d '/NetworkConfiguration/${name}' -s '/NetworkConfiguration' -t elem -n ${name}"
        + " -s '/NetworkConfiguration/${name}' -t elem -n string -v ${value}";
      kanidmButton = ''<form action="https://${host}/sso/OID/start/kanidm"><button class="raised block emby-button button-submit">Sign in with Kanidm</button></form>'';
    in ''
      if [ -f ${networkXml} ]; then
        ${pkgs.xmlstarlet}/bin/xmlstarlet ed -L \
          ${setList "LocalNetworkAddresses" "127.0.0.1"} \
          ${set "AutoDiscovery" "false"} \
          ${setList "KnownProxies" "127.0.0.1"} \
          ${set "EnableRemoteAccess" "true"} \
          ${networkXml}
      fi
      if [ -f ${brandingXml} ]; then
        ${pkgs.xmlstarlet}/bin/xmlstarlet ed -L \
          -d '/BrandingOptions/LoginDisclaimer' \
          -s '/BrandingOptions' -t elem -n LoginDisclaimer -v '${kanidmButton}' \
          ${brandingXml}
      fi
    '';

    # Single sign-on through Kanidm (see kanidm.nix) with the SSO-Auth plugin from the
    # MaxRink/jellyfin-plugin-sso fork. Only `jellyfin_users` gets in. Admin rights and library
    # access stay managed in Jellyfin itself. Existing accounts keep their passwords (TVs/apps; or
    # Quick Connect); accounts the plugin creates get an unknown random one.
    # The plugin and its settings live in Jellyfin's data folder, so they're set up once in the UI:
    #   Dashboard -> Plugins -> Repositories (+):
    #     https://raw.githubusercontent.com/MaxRink/jellyfin-plugin-sso/manifest-release/manifest.json
    #   then install "SSO Authentication" and restart Jellyfin. Its settings page, provider `kanidm`:
    #     OpenID Endpoint:   https://auth.<domain>/oauth2/openid/jellyfin
    #     Client ID:         jellyfin
    #     Secret file:       /run/agenix/kanidm-oauth-jellyfin   (leave the secret itself empty)
    #     Enabled:           on
    #     Enable Authorization by Plugin: off (on, it would rewrite admin rights and library access
    #                        from the roles on every login)
    #     Roles:             user        Role Claim: jellyfin_roles        Scopes: jellyfin_roles
    #     Scheme Override:   https       (Jellyfin only sees http from nginx)
    #     Do Not Adopt Existing Accounts By Username: off (a first Kanidm login takes over the
    #                        Jellyfin account with the same name; after that, accounts are linked
    #                        by Kanidm's internal id)
    services.kanidm.provision.systems.oauth2.jellyfin = {
      displayName = "Jellyfin";
      imageFile = "${pkgs.jellyfin-web}/share/jellyfin-web/favicons/touchicon512.png"; # Kanidm apps page
      # The plugin answers on /redirect/ when a login starts at /start/, on /r/ when it starts at /p/
      originUrl = [
        "https://${host}/sso/OID/redirect/kanidm"
        "https://${host}/sso/OID/r/kanidm"
      ];
      originLanding = "https://${host}/sso/OID/start/kanidm"; # straight into the Kanidm login
      basicSecretFile = config.age.secrets.kanidm-oauth-jellyfin.path;
      preferShortUsername = true; # preferred_username = "pgattic", matched to Jellyfin usernames
      # The plugin requests its role claim as a scope (see above), so it has to be allowed here too
      scopeMaps.jellyfin_users = [ "openid" "profile" "jellyfin_roles" ];
      claimMaps.jellyfin_roles.valuesByGroup = {
        admins = [ "admin" ];
        jellyfin_users = [ "user" ];
      };
    };
    # Read by Kanidm (owner) and by the plugin inside Jellyfin (group)
    age.secrets.kanidm-oauth-jellyfin = {
      file = ../../../secrets/kanidm-oauth-jellyfin.age;
      owner = "kanidm"; group = "jellyfin"; mode = "0440";
    };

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

    services.nginx.virtualHosts.${host} = {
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
