{ self, ... }: let
  port = 2283;
  host = "photos.${self.lib.server.domain}";
  authHost = "auth.${self.lib.server.domain}";
in {
  flake.nixosModules.immich = { config, ... }: {
    services.immich = {
      inherit port;
      enable = true;
      host = "127.0.0.1";
      accelerationDevices = null;
      settings = {
        newVersionCheck.enabled = false;
        # Single sign-on through Kanidm (see kanidm.nix); only the `immich_users` group gets in.
        # Existing users are linked on first SSO login by matching email (emails are in the
        # kanidm-persons secret); anyone else in the group gets an account created on first login
        # (they need an email in Kanidm). Password login stays on.
        oauth = {
          enabled = true;
          buttonText = "Login with Kanidm";
          issuerUrl = "https://${authHost}/oauth2/openid/immich";
          clientId = "immich";
          clientSecret._secret = config.age.secrets.kanidm-oauth-immich.path;
          tokenEndpointAuthMethod = "client_secret_basic";
          signingAlgorithm = "ES256"; # Kanidm's default; Immich assumes RS256
          autoRegister = true; # safe: Kanidm only lets `immich_users` through
          # The mobile app can't use a custom app.immich:// redirect with Kanidm; Immich's HTTPS
          # mobile redirect bounces back into the app instead.
          mobileOverrideEnabled = true;
          mobileRedirectUri = "https://${host}/api/oauth/mobile-redirect";
        };
      };
      mediaLocation = "/tank/store/immich";
    };
    services.kanidm.provision.systems.oauth2.immich = {
      displayName = "Immich";
      imageFile = "${config.services.immich.package}/lib/node_modules/immich/build/www/icon.svg"; # app icon on Kanidm's apps page
      originUrl = [
        "https://${host}/auth/login"
        "https://${host}/user-settings"
        "https://${host}/api/oauth/mobile-redirect"
      ];
      originLanding = "https://${host}/auth/login?autoLaunch=1";
      basicSecretFile = config.age.secrets.kanidm-oauth-immich.path;
      preferShortUsername = true;
      scopeMaps.immich_users = [ "openid" "email" "profile" ];
      # Immich admin status follows the Kanidm `admins` group (people without the claim are unchanged)
      claimMaps.immich_role = {
        joinType = "ssv"; # a plain "admin" string; Immich compares with === and an array would demote
        valuesByGroup.admins = [ "admin" ];
      };
    };
    age.secrets.kanidm-oauth-immich = {
      file = ../../../secrets/kanidm-oauth-immich.age;
      owner = "kanidm"; group = "immich"; mode = "0440";
    };
    services.postgresql = {
      dataDir = "/tank/appdata/postgresql/${config.services.postgresql.package.psqlSchema}";
    };
    systemd.services.immich-server.after = [ "zfs-mount.service" ];
    systemd.services.immich-server.requires = [ "zfs-mount.service" ];
    systemd.services.postgresql.after = [ "zfs-mount.service" ];
    systemd.services.postgresql.requires = [ "zfs-mount.service" ];
    users.users.immich.extraGroups = [ "copypartyaccess" ];

    services.nginx.virtualHosts.${host} = {
      enableACME = true;
      forceSSL = true;
      locations."/" = {
        proxyPass = "http://127.0.0.1:${builtins.toString port}";
        proxyWebsockets = true;
        extraConfig = ''
          client_max_body_size 50000M;
          proxy_read_timeout   600s;
          proxy_send_timeout   600s;
          send_timeout         600s;
        '';
      };
    };
  };
}
