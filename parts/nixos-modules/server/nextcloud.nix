{ self, ... }: {
  flake.nixosModules.nextcloud = { config, pkgs, ... }: let
    cfg = self.lib.server;
  in {
    services.nextcloud = {
      enable = true;
      package = pkgs.nextcloud34;
      hostName = "cloud.${cfg.domain}";
      https = true;

      home = "${cfg.paths.store}/nextcloud";
      maxUploadSize = "50G";

      database.createLocally = true;
      config = {
        dbtype = "pgsql";
        adminuser = "pgattic";
        adminpassFile = config.age.secrets.nextcloud-admin-pass.path; # initial admin password (see README)
      };

      settings = {
        default_phone_region = "US";
        log_type = "systemd";
      };
    };
    age.secrets.nextcloud-admin-pass = {
      file = ../../../secrets/nextcloud-admin-pass.age; # create it before enabling (see README)
      owner = "root"; group = "root"; mode = "0400";
    };

    systemd.services.nextcloud-setup = {
      after = [ "zfs-mount.service" ];
      requires = [ "zfs-mount.service" ];
    };
    systemd.services.postgresql = {
      after = [ "zfs-mount.service" ];
      requires = [ "zfs-mount.service" ];
    };

    services.nginx.virtualHosts."cloud.${cfg.domain}" = {
      enableACME = true;
      forceSSL = true;
    };
  };
}
