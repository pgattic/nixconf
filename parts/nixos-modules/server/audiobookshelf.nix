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
    #   Allowed Mobile Redirect URIs: audiobookshelf://oauth  (the default)
    services.kanidm.provision.systems.oauth2.audiobookshelf = {
      displayName = "Audiobookshelf";
      originUrl = [
        "https://${host}/auth/openid/callback"
        "https://${host}/auth/openid/mobile-redirect"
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
