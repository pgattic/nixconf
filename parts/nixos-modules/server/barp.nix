{ inputs, self, ... }: let port = 3251; in {
  flake.nixosModules.barp = { config, lib, ... }: let
    hashSecrets = [ "pgattic" "guest" ];
  in {
    imports = [
      inputs.barp.nixosModules.default
    ];

    services.barp = {
      inherit port;
      enable = true;
      romsPath = "/tank/media/roms";
      savesPath = "/tank/store/barp";
      users = lib.genAttrs hashSecrets (name: {
        passwordHashFile = config.age.secrets."barp-hash-${name}".path;
      });
    };

    # barp runs as a DynamicUser (no fixed uid to own a file) and reads the hash files directly,
    # so it gets them through a group
    users.groups.barp-secrets = { };
    age.secrets = lib.genAttrs (map (name: "barp-hash-${name}") hashSecrets) (secret: {
      file = ../../../secrets/${secret}.age;
      owner = "root"; group = "barp-secrets"; mode = "0440";
    });

    systemd.services.barp = {
      after = [ "zfs-mount.service" ];
      requires = [ "zfs-mount.service" ];
      serviceConfig = {
        SupplementaryGroups = [ "barp-secrets" ];
        # barp always listens on 0.0.0.0 (no bind option yet), so only let localhost (nginx) talk to it
        IPAddressAllow = "localhost";
        IPAddressDeny = "any";
      };
    };

    systemd.tmpfiles.rules = [
      "d /tank/store/barp 0750 barp barp -"
    ];

    services.nginx.virtualHosts."roms.${self.lib.server.domain}" = {
      enableACME = true;
      forceSSL = true;
      locations."/" = {
        proxyPass = "http://127.0.0.1:${builtins.toString port}";
        proxyWebsockets = true;
        extraConfig = ''
          client_max_body_size 30m;
        '';
      };
    };
  };
}
