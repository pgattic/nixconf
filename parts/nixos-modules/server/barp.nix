{ inputs, self, ... }: let
  port = 3251;
  host = "roms.${self.lib.server.domain}";
  authHost = "auth.${self.lib.server.domain}";
in {
  flake.nixosModules.barp = { config, lib, ... }: let
    hashSecrets = [ "pgattic" "guest" ];
  in {
    imports = [
      inputs.barp.nixosModules.default
    ];

    # Listens on 127.0.0.1 (the module's default); only reachable through nginx.
    # Logins: password (the hash files below) and Kanidm (only the `barp_users` group).
    services.barp = {
      inherit port;
      enable = true;
      romsPath = "/tank/media/roms";
      savesPath = "/tank/store/barp";
      publicUrl = "https://${host}";
      # pgattic can use either login; a user without passwordHashFile is Kanidm-only
      users = lib.genAttrs hashSecrets (name: {
        passwordHashFile = config.age.secrets."barp-hash-${name}".path;
      });
      oidc = {
        enable = true;
        issuer = "https://${authHost}/oauth2/openid/barp";
        clientSecretFile = config.age.secrets.kanidm-oauth-barp.path;
        displayName = "Kanidm";
        allowedGroups = [ "barp_users" ];
      };
    };

    # The module hands secrets to barp with LoadCredential (read by systemd as root)
    age.secrets = lib.genAttrs (map (name: "barp-hash-${name}") hashSecrets) (secret: {
      file = ../../../secrets/${secret}.age;
      owner = "root"; group = "root"; mode = "0400";
    }) // {
      kanidm-oauth-barp = {
        file = ../../../secrets/kanidm-oauth-barp.age;
        owner = "kanidm"; group = "kanidm"; mode = "0400"; # Kanidm's provisioning reads it too
      };
    };

    services.kanidm.provision.systems.oauth2.barp = {
      displayName = "BARP";
      originUrl = "https://${host}/auth/oidc/callback";
      originLanding = "https://${host}/auth/oidc/login"; # straight into the Kanidm login, not barp's login page
      basicSecretFile = config.age.secrets.kanidm-oauth-barp.path;
      preferShortUsername = true; # preferred_username = "pgattic", matching the barp users
      scopeMaps.barp_users = [ "openid" "profile" "groups" ];
    };

    systemd.services.barp = {
      after = [ "zfs-mount.service" ];
      requires = [ "zfs-mount.service" ];
    };

    systemd.tmpfiles.rules = [
      "d /tank/store/barp 0750 barp barp -"
    ];

    services.nginx.virtualHosts.${host} = {
      enableACME = true;
      forceSSL = true;
      locations."/" = {
        proxyPass = "http://127.0.0.1:${builtins.toString port}";
        proxyWebsockets = true;
        extraConfig = ''
          client_max_body_size 70m; # barp accepts saves up to 64 MiB
        '';
      };
    };
  };
}
