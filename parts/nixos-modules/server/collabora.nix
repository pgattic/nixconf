{ self, ... }: let
  port = 9980;
  host = "office.${self.lib.server.domain}";
  filesHost = "files.${self.lib.server.domain}";
in {
  # Collabora Online at https://office.<domain>: the office editor FileBrowser Quantum opens
  # documents in (see filebrowser-quantum.nix). It has no logins or files of its own: FileBrowser
  # hands the browser a signed link, and Collabora loads and saves the document through
  # FileBrowser's WOPI API (directly on localhost, not through nginx).
  flake.nixosModules.collabora = { ... }: {
    services.collabora-online = {
      enable = true;
      inherit port;
      settings = {
        server_name = host;
        net = {
          listen = "loopback"; # only reached through nginx
          proto = "IPv4"; # with the default ("all"), loopback means only ::1, not 127.0.0.1
          # Only FileBrowser's site may embed the editor
          content_security_policy = "frame-ancestors https://${filesHost};";
          # REST API callers (document conversion etc.); everything arrives from nginx on
          # localhost, so the public endpoints are also blocked in nginx below
          post_allow.host = [ ''127\.0\.0\.1'' ''::ffff:127\.0\.0\.1'' "::1" ];
        };
        ssl = {
          enable = false; # nginx does TLS
          termination = true; # ...so links it generates are https
        };
        # Documents may only come from our FileBrowser (the WOPI address it gives Collabora)
        storage.wopi.alias_groups."@mode" = "groups";
        admin_console.enable = false;
        fetch_update_check = 0; # updates come with the system
      };
      aliasGroups = [ { host = "http://127.0.0.1:2292"; } ]; # FileBrowser's port (filebrowser-quantum.nix)
    };

    services.nginx.virtualHosts.${host} = {
      enableACME = true;
      forceSSL = true;
      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString port}";
        proxyWebsockets = true;
        extraConfig = ''
          client_max_body_size 0;
          proxy_read_timeout 36000s; # editing sessions are long-lived websockets
        '';
      };
      # Collabora's REST API (convert any uploaded file, thumbnails, ...) needs no login; nothing
      # here uses it, so keep it off the internet. Editing goes through /cool/<WOPISrc>/ws.
      locations."~ ^/(cool|lool)/(convert-to|extract-link-targets|extract-document-structure|transform-document-structure|get-thumbnail|render-search-result)".return = "403";
    };
  };
}
