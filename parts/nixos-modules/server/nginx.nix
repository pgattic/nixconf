{
  flake.nixosModules.nginx = { ... }: {
    services.nginx = {
      enable = true;
      recommendedProxySettings = true;
      recommendedTlsSettings = true;
      # (server_tokens is already off by default: responses say "nginx" without a version)

      # Security headers for every site, each one only when the app didn't send its own (several
      # do, with stricter values: Kanidm, barp, scripguessr, Audiobookshelf), so nothing is
      # duplicated or overridden. An empty value makes nginx leave the header out.
      commonHttpConfig = ''
        map $upstream_http_strict_transport_security $sec_hsts {
          ""      "max-age=31536000";
          default "";
        }
        map $upstream_http_x_content_type_options $sec_nosniff {
          ""      "nosniff";
          default "";
        }
        map $upstream_http_referrer_policy $sec_referrer {
          ""      "strict-origin-when-cross-origin";
          default "";
        }
        # Clickjacking: only when the app sets neither X-Frame-Options nor a CSP (which may
        # already have frame-ancestors)
        map "$upstream_http_x_frame_options$upstream_http_content_security_policy" $sec_frame {
          ""      "SAMEORIGIN";
          default "";
        }
        add_header Strict-Transport-Security $sec_hsts always;
        add_header X-Content-Type-Options $sec_nosniff always;
        add_header Referrer-Policy $sec_referrer always;
        add_header X-Frame-Options $sec_frame always;
        # NOTE: an add_header in a server or location drops all of these there (the build's
        # config check, gixy, rejects that; it doesn't understand add_header_inherit).
      '';
    };
    networking.firewall.allowedTCPPorts = [
      80 # HTTP
      443 # HTTPS
    ];
  };
}
