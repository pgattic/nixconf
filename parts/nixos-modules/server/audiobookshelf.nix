{ self, ... }: let
  port = 3682;
  host = "library.${self.lib.server.domain}";
in {
  flake.nixosModules.audiobookshelf = { config, ... }: {
    services.audiobookshelf = {
      enable = true;
      port = port;
    };
    users.users.audiobookshelf.extraGroups = [ "media" ];

    # Sandboxing (the module sets none): the whole system is read-only, except its state and the
    # library folders it saves uploads, podcast episodes and covers into. No MemoryDenyWriteExecute:
    # Node's JIT needs writable+executable memory.
    systemd.services.audiobookshelf.serviceConfig = {
      ProtectSystem = "strict";
      ReadWritePaths = [ "${self.lib.server.paths.media}/audiobooks" "${self.lib.server.paths.media}/books" ];
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      NoNewPrivileges = true;
      CapabilityBoundingSet = "";
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      ProtectClock = true;
      ProtectHostname = true;
      ProtectProc = "invisible";
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      RestrictAddressFamilies = [ "AF_UNIX" "AF_INET" "AF_INET6" "AF_NETLINK" ];
      SystemCallArchitectures = "native";
      SystemCallFilter = [ "@system-service" ];
    };

    # Single sign-on through Kanidm (see kanidm.nix); only `audiobookshelf_users` gets in.
    # Audiobookshelf keeps its OIDC settings in its own database, so they're entered once in the
    # web UI (Settings -> Authentication -> OpenID Connect):
    #   Issuer URL:            https://auth.<domain>/oauth2/openid/audiobookshelf  (then "Auto-populate")
    #   Client ID:             audiobookshelf
    #   Client Secret:         sudo cat /run/agenix/kanidm-oauth-audiobookshelf
    #   Signing Algorithm:     ES256
    #   Match existing users by: username
    #   Auto Register:         on
    #   Group Claim:           abs_groups
    #   Auto Launch:           on (the login page goes straight to Kanidm; /login?autoLaunch=0 skips it)
    #   Button text:           Login with Kanidm
    #   Allowed Mobile Redirect URIs: audiobookshelf://oauth  (the default)
    services.kanidm.provision.systems.oauth2.audiobookshelf = {
      displayName = "Audiobookshelf";
      imageFile = "${config.services.audiobookshelf.package}/lib/node_modules/audiobookshelf/client/dist/icon.svg"; # app icon on Kanidm's apps page
      originUrl = [
        "https://${host}/auth/openid/callback"
        "https://${host}/auth/openid/mobile-redirect"
        # ABS also lives under its internal /audiobookshelf base path, and with "Subfolder for
        # redirect URLs" set to it (the UI default here) it sends these instead
        "https://${host}/audiobookshelf/auth/openid/callback"
        "https://${host}/audiobookshelf/auth/openid/mobile-redirect"
      ];
      originLanding = "https://${host}/login";
      basicSecretFile = config.age.secrets.kanidm-oauth-audiobookshelf.path;
      preferShortUsername = true; # preferred_username = "pgattic", which ABS matches existing users on
      # Audiobookshelf requests its group claim's name as a scope, so it has to be allowed here too
      scopeMaps.audiobookshelf_users = [ "openid" "email" "profile" "abs_groups" ];
      # Roles: ABS picks the highest of admin > user > guest from this list.
      claimMaps.abs_groups.valuesByGroup = {
        admins = [ "admin" ];
        audiobookshelf_users = [ "user" ];
      };
    };
    age.secrets.kanidm-oauth-audiobookshelf = {
      file = ../../../secrets/kanidm-oauth-audiobookshelf.age;
      owner = "kanidm"; group = "kanidm"; mode = "0400";
    };

    services.nginx.virtualHosts.${host} = {
      enableACME = true;
      forceSSL = true;
      locations."/" = {
        proxyPass = "http://127.0.0.1:${builtins.toString port}";
        proxyWebsockets = true;
      };
    };
  };
}
