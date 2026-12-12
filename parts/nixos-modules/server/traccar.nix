{ self, ... }: let port = 8082; in {
  flake.nixosModules.traccar = {
    services.traccar = {
      enable = true;
      settings = {
        web = {
          port = builtins.toString port;
          address = "127.0.0.1"; # only reachable through nginx
        };
        # Traccar starts ~250 device protocols (ports 5001-5268) by default. Only OsmAnd (Traccar
        # Client app) is used; its reports reach it through the web server (traccar.<domain>),
        # which forwards them to http://localhost:5055.
        protocols.enable = "osmand";
        osmand.address = "127.0.0.1";
      };
    };

    services.nginx.virtualHosts."traccar.${self.lib.server.domain}" = {
      enableACME = true;
      forceSSL = true;
      locations."/" = {
        proxyPass = "http://127.0.0.1:${builtins.toString port}";
        proxyWebsockets = true;
      };
    };
  };
}
