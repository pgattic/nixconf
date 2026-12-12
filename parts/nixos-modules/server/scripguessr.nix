{ inputs, self, ... }: let port = 6234; in {
  flake.nixosModules.scripguessr = { lib, config, ... }: {
    imports = [
      inputs.scripguessr.nixosModules.default
    ];

    services.scripguessr = {
      enable = true;
      port = port;
      hostName = "scripguessr.${self.lib.server.domain}";
      environmentFile = config.age.secrets.scripguessr-env.path; # SECRET_KEY_BASE etc.
      configureNginx = false;
    };
    age.secrets.scripguessr-env = {
      file = ../../../secrets/scripguessr-env.age;
      owner = "root"; group = "root"; mode = "0400"; # read by systemd (EnvironmentFile)
    };

    # Keep the Rust database intact; Phoenix uses a separate database.
    services.postgresql.ensureDatabases = [ "scripguessr_phoenix" ];
    systemd.services.postgresql-setup.postStart = lib.mkAfter ''
      psql --host=/run/postgresql --port=${toString config.services.postgresql.settings.port} \
        --dbname=postgres --set=ON_ERROR_STOP=1 \
        --command='ALTER DATABASE "scripguessr_phoenix" OWNER TO "scripguessr";'
    '';
    systemd.services.scripguessr.environment.PGDATABASE = lib.mkForce "scripguessr_phoenix";

    # Extra sandboxing on top of the module's (ProtectSystem=strict, PrivateTmp, ...). No
    # MemoryDenyWriteExecute: the BEAM JIT needs writable+executable memory.
    systemd.services.scripguessr.serviceConfig = {
      PrivateDevices = true;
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

    services.nginx.virtualHosts."scripguessr.${self.lib.server.domain}" = {
      enableACME = true;
      forceSSL = true;
      locations."/" = {
        proxyPass = "http://127.0.0.1:${builtins.toString port}";
        proxyWebsockets = true;
      };
    };
  };
}
