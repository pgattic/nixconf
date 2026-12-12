{ self, ... }: let
  port = 2285;
  host = "git.${self.lib.server.domain}";
  authHost = "auth.${self.lib.server.domain}";
in {
  flake.nixosModules.forgejo = { config, lib, pkgs, ... }: {
    services.forgejo = {
      enable = true;
      package = pkgs.forgejo; # Defaults to forgejo-lts
      stateDir = "/tank/store/forgejo";
      settings = {
        server = rec {
          DOMAIN = host;
          ROOT_URL = "https://${DOMAIN}/";
          HTTP_ADDR = "127.0.0.1";
          HTTP_PORT = port;
        };
        service.DISABLE_REGISTRATION = true;
        DEFAULT.APP_NAME = "Corless Family Git Forge";
        repository.DEFAULT_BRANCH = "master";
      };
    };
    systemd.services.forgejo.after = [ "zfs-mount.service" ];
    systemd.services.forgejo.requires = [ "zfs-mount.service" ];

    # Single sign-on through Kanidm (see kanidm.nix). Existing accounts are linked on first SSO
    # login by entering the old Forgejo password once (Forgejo's default ACCOUNT_LINKING = login).
    services.kanidm.provision.systems.oauth2.forgejo = {
      displayName = "Forgejo";
      imageFile = "${config.services.forgejo.package.src}/public/assets/img/logo.svg"; # app icon on Kanidm's apps page
      originUrl = "https://${host}/user/oauth2/kanidm/callback";
      originLanding = "https://${host}/user/oauth2/kanidm";
      basicSecretFile = config.age.secrets.kanidm-oauth-forgejo.path;
      preferShortUsername = true;
      allowInsecureClientDisablePkce = true; # Forgejo 17 doesn't send PKCE for OIDC
      scopeMaps.forgejo_users = [ "openid" "email" "profile" ];
    };
    age.secrets.kanidm-oauth-forgejo = {
      file = ../../../secrets/kanidm-oauth-forgejo.age;
      owner = "kanidm"; group = "forgejo"; mode = "0440";
    };
    # Create or update the "kanidm" login source after Forgejo's own migrations.
    # Failures only log a warning, so a problem here never keeps Forgejo (and git) down.
    systemd.services.forgejo.preStart = lib.mkAfter ''
      args=(
        --name kanidm
        --provider openidConnect
        --key forgejo
        --secret "$(cat ${config.age.secrets.kanidm-oauth-forgejo.path})"
        --auto-discover-url https://${authHost}/oauth2/openid/forgejo/.well-known/openid-configuration
        --scopes "openid email profile"
      )
      id=$(forgejo admin auth list | ${pkgs.gawk}/bin/awk '$2 == "kanidm" { print $1 }') || id=""
      if [ -n "$id" ]; then
        forgejo admin auth update-oauth --id "$id" "''${args[@]}" \
          || echo "warning: failed to update the kanidm login source" >&2
      else
        forgejo admin auth add-oauth "''${args[@]}" \
          || echo "warning: failed to add the kanidm login source" >&2
      fi
    '';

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
