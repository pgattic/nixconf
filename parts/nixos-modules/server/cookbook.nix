{ inputs, self, ... }: {
  # The cookbook (pgattic/cookbook on the Forgejo), built into a static site at build time and
  # served straight from the Nix store. Nothing runs on the server for it.
  # To publish changes: push them to the forge, then
  #   nix flake update cookbook   # pins the new commit in flake.lock
  # and rebuild corlessfam. A broken template fails the rebuild, and the old site stays up.
  flake.nixosModules.cookbook = { pkgs, ... }: let
    site = pkgs.runCommand "cookbook-site" {
      nativeBuildInputs = [ pkgs.zola ];
      # Zola sets up an HTTPS client at startup (for load_data) and panics without CA certs,
      # even though nothing is downloaded
      SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
    } ''
      cp -r ${inputs.cookbook} src
      chmod -R u+w src
      cd src
      zola build --output-dir $out
    '';
  in {
    services.nginx.virtualHosts."cookbook.${self.lib.server.domain}" = {
      forceSSL = true;
      enableACME = true;
      root = site;

      locations."/" = {
        extraConfig = ''
          try_files $uri $uri/ =404;
        '';
      };

      extraConfig = ''
        error_page 404 /404.html;

        # Cache static assets aggressively
        location ~* \.(css|js|png|jpg|jpeg|gif|svg|webp|ico|woff2?)$ {
          expires 30d; # Cache-Control: max-age=2592000 (no add_header here: it would drop the security headers from nginx.nix)
          try_files $uri =404;
        }
      '';
    };
  };
}
