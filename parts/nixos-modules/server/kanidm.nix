{ self, ... }: let
  port = 8443;
  host = "auth.${self.lib.server.domain}";
  backupDir = "${self.lib.server.paths.appdata}/kanidm-backups";
in {
  # Kanidm: single sign-on (OIDC) for the web services, at https://auth.<domain>.
  #
  # People, groups and OIDC clients are declared here (and in each app's module) and applied by
  # kanidm-provision on every start. Passwords are NOT declared: each person sets up their own
  # credentials (password + TOTP, or a passkey) via a one-time reset link:
  #   sudo cat /run/agenix/kanidm-idm-admin      # idm_admin's password
  #   kanidm login -D idm_admin
  #   kanidm person credential create-reset-token <name> -D idm_admin
  #
  # The repo is public, so email addresses live in the `kanidm-persons` agenix secret, which is
  # deep-merged over the persons below:
  #   { "persons": { "pgattic": { "mailAddresses": [ "..." ] }, ... } }
  #
  # Removing a person/group here deletes it from Kanidm (provision.autoRemove).
  flake.nixosModules.kanidm = { config, pkgs, ... }: let
    certDir = config.security.acme.certs.${host}.directory;
  in {
    services.kanidm = {
      # Upgrades must go one minor version at a time (1.12 -> 1.13 -> ...), never skip.
      package = pkgs.kanidmWithSecretProvisioning_1_12;

      # `kanidm` CLI for admin tasks, pointed at this server
      client.enable = true;
      client.settings.uri = "https://${host}";

      server.enable = true;
      server.settings = {
        origin = "https://${host}";
        domain = host; # Baked into every identity (name@auth.<domain>); painful to change later
        bindaddress = "127.0.0.1:${toString port}";
        # Kanidm insists on TLS even behind a reverse proxy; reuse nginx's ACME certificate.
        tls_chain = "${certDir}/fullchain.pem";
        tls_key = "${certDir}/key.pem";
        # The database lives in /var/lib/kanidm (not on tank), so keep nightly copies on tank,
        # where sanoid and restic pick them up.
        online_backup = {
          path = backupDir;
          schedule = "30 3 * * *"; # before restic's 04:00 run
          versions = 7;
        };
      };

      provision = {
        enable = true;
        idmAdminPasswordFile = config.age.secrets.kanidm-idm-admin.path;
        extraJsonFile = config.age.secrets.kanidm-persons.path;

        # One `<app>_users` group per app: an app's OIDC client only lets its own group in, so
        # granting or revoking access is just editing a person's `groups` below.
        # `admins` grants admin rights in every app that supports a role claim (Immich, Jellyfin, ...).
        groups = {
          admins = { };
          forgejo_users = { };
          immich_users = { };
          audiobookshelf_users = { };
          copyparty_users = { };
          filebrowser_users = { }; # FileBrowser Quantum trial
          jellyfin_users = { };
        };

        persons = {
          pgattic = {
            displayName = "Preston";
            groups = [ "admins" "forgejo_users" "immich_users" "audiobookshelf_users" "copyparty_users" "filebrowser_users" "jellyfin_users" ];
          };
          skylar = { displayName = "Skylar"; groups = [ "immich_users" "audiobookshelf_users" "copyparty_users" "jellyfin_users" ]; };
          rgattic = { displayName = "Ryan"; groups = [ "audiobookshelf_users" "copyparty_users" "jellyfin_users" ]; };
          jstucor = { displayName = "Jacob"; groups = [ "copyparty_users" "jellyfin_users" ]; };
          maureen = { displayName = "Maureen"; groups = [ "immich_users" ]; };
          fia = { displayName = "Sophia"; groups = [ "jellyfin_users" ]; };
          sanomer = { displayName = "Niko"; groups = [ "jellyfin_users" ]; };
        };
        # OIDC clients are declared in each app's module (services.kanidm.provision.systems.oauth2.<app>).
      };
    };

    # Read nginx's ACME certificate for auth.<domain>, and restart when it renews.
    users.users.kanidm.extraGroups = [ "nginx" ];
    security.acme.certs.${host}.reloadServices = [ "kanidm.service" ];
    systemd.services.kanidm = {
      wants = [ "acme-${host}.service" ];
      after = [ "acme-${host}.service" "zfs-mount.service" ];
      requires = [ "zfs-mount.service" ];
    };

    systemd.tmpfiles.rules = [
      "d ${backupDir} 0700 kanidm kanidm - -"
    ];

    services.nginx.virtualHosts.${host} = {
      enableACME = true;
      forceSSL = true;
      locations."/" = {
        proxyPass = "https://127.0.0.1:${toString port}";
        # Upstream is localhost with the same cert; no need to verify it
        extraConfig = ''
          proxy_ssl_server_name on;
          proxy_ssl_name ${host};
        '';
      };
    };

    age.secrets.kanidm-persons = {
      file = ../../../secrets/kanidm-persons.age;
      owner = "kanidm"; group = "kanidm"; mode = "0400";
    };
    age.secrets.kanidm-idm-admin = {
      file = ../../../secrets/kanidm-idm-admin.age;
      owner = "kanidm"; group = "kanidm"; mode = "0400";
    };
  };
}
