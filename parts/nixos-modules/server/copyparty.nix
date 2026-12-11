{ inputs, self, ... }: let port = 3683; in {
  flake.nixosModules.copyparty = { config, lib, ... }: let cfg = self.lib.server; in {

    imports = [ inputs.copyparty.nixosModules.default ];
    nixpkgs.overlays = [ inputs.copyparty.overlays.default ];

    users.groups.copypartyaccess = {};

    users.users.copyparty = {
      extraGroups = [ "copypartyaccess" ];
    };

    services.copyparty = {
      enable = true;
      settings = {
        i = "127.0.0.1";
        p = [ port ];
        md-hist = "/var/lib/copyparty/md-hist"; # Store markdown backups externally
        # Enable file indexing + search on all volumes (scan on startup and watch for changes)
        e2dsa = true;
        # I was told to put these three for some reason
        xff-hdr = "x-forwarded-for";
        xff-src = [ "127.0.0.1" "::1" ];
        rproxy = 1;
        # Log in whoever oauth2-proxy (i.e. Kanidm) says this is, using the copyparty account of the
        # same name. Only trusted from xff-src (nginx), which always overwrites the header.
        idp-h-usr = "x-idp-user";
        # IdP mode drops password login by default (auth-ord = idp,ipu); keep both. With `pw` in
        # here, the login page shows the password field *and* a button for Kanidm.
        auth-ord = "idp,pw";
        idp-login = "/oauth2/start?rd={dst}";
        idp-login-t = "Login with Kanidm";
      };
      accounts = {
        pgattic.passwordFile = config.age.secrets.copyparty-pgattic.path;
        rgattic.passwordFile = config.age.secrets.copyparty-rgattic.path;
        skylar.passwordFile = config.age.secrets.copyparty-skylar.path;
        jstucor.passwordFile = config.age.secrets.copyparty-jstucor.path;
        guest.passwordFile = builtins.toFile "copyparty-guest-password" "guest";
      };
      volumes = {
        "/pgattic" = {
          path = "${cfg.paths.store}/pgattic";
          access = {
            A = [ "pgattic" ];
          };
        };
        "/skylar" = {
          path = "${cfg.paths.store}/skylar";
          access = {
            A = [ "skylar" ];
          };
        };
        "/cookbook" = {
          path = "${cfg.paths.store}/cookbook";
          access = {
            A = [ "pgattic" "skylar" ];
          };
          flags = {
            d2d = true; # No indexing/search for this volume
          };
        };
        "/roms" = {
          path = "${cfg.paths.media}/roms";
          access = {
            A = [ "pgattic" ];
            r = [ "guest" ];
          };
        };
        "/family" = {
          path = "${cfg.paths.store}/family";
          access = {
            A = [ "pgattic" "skylar" ];
          };
        };
        "/shared" = {
          path = "${cfg.paths.store}/files/shared";
          access = {
            A = [ "jstucor" "pgattic" "rgattic" "skylar" ];
            r = [ "guest" ];
          };
        };
        "/corless-archive" = {
          path = "${cfg.paths.store}/corless-archive";
          access = {
            A = [ "jstucor" "pgattic" "rgattic" "skylar" ];
          };
        };
      };
    };

    # Make files group readable/writeable, so other copypartyaccess services (FileBrowser) can edit them
    systemd.services.copyparty.serviceConfig.UMask = lib.mkForce "0002";

    systemd.tmpfiles.rules = [
      "d ${cfg.paths.store}/pgattic 2775 root copypartyaccess - -"
      "d ${cfg.paths.store}/skylar 2775 root copypartyaccess - -"
      "d ${cfg.paths.store}/cookbook 2775 root copypartyaccess - -"
      "d ${cfg.paths.media}/roms 2775 root copypartyaccess - -"
      "d ${cfg.paths.store}/family 2775 root copypartyaccess - -"
      "d ${cfg.paths.store}/files/shared 2775 root copypartyaccess - -"
      "d ${cfg.paths.store}/corless-archive 2775 root copypartyaccess - -"
      "d /var/lib/copyparty/md-hist 0700 copyparty copyparty - -"
    ];

    # If perms keep getting broken, replace the tmpfiles rules with this
    # systemd.services.copypartyaccess-acl = {
    #   description = "Ensure default ACLs for copyparty-accessible dirs";
    #   wantedBy = [ "multi-user.target" ];
    #   after = [ "local-fs.target" ];
    #   serviceConfig = { Type = "oneshot"; };
    #   path = [ pkgs.acl pkgs.coreutils ];
    #   script = ''
    #     set -euo pipefail
    #
    #     for d in \
    #       ${lib.escapeShellArg "${cfg.paths.store}/pgattic"} \
    #       ${lib.escapeShellArg "${cfg.paths.store}/skylar"} \
    #       ${lib.escapeShellArg "${cfg.paths.store}/cookbook"}
    #     do
    #       # ensure group and setgid bit
    #       chgrp -R copypartyaccess "$d" || true
    #       chmod 2775 "$d" || true
    #
    #       # ensure existing files are group-writable
    #       chmod -R g+rwX "$d" || true
    #
    #       # defaults for NEW files/dirs
    #       setfacl -R -m g:copypartyaccess:rwx "$d" || true
    #       setfacl -R -m d:g:copypartyaccess:rwx "$d" || true
    #       setfacl -R -m d:o::0 "$d" || true
    #     done
    #   '';
    # };

    # Optional single sign-on: nginx asks oauth2-proxy about every request. With a Kanidm session
    # (only the `copyparty_users` group can get one, see kanidm.nix), copyparty logs you in via the
    # X-Idp-User header; without one, the request goes through untouched and copyparty's own logins
    # (passwords, WebDAV, share links) work as before.
    #   Sign in with Kanidm:  https://files.<domain>/sso
    #   Sign out of Kanidm:   https://files.<domain>/oauth2/sign_out
    services.oauth2-proxy = {
      enable = true;
      provider = "oidc";
      oidcIssuerUrl = "https://auth.${cfg.domain}/oauth2/openid/copyparty";
      clientID = "copyparty";
      clientSecretFile = config.age.secrets.kanidm-oauth-copyparty.path;
      keyFile = config.age.secrets.oauth2-proxy-env.path; # OAUTH2_PROXY_COOKIE_SECRET=...
      email.domains = [ "*" ]; # Kanidm already decides who's allowed
      setXauthrequest = true;
      reverseProxy = true;
      trustedProxyIP = [ "127.0.0.1" "::1" ]; # only nginx may set X-Forwarded-*
      approvalPrompt = "auto"; # don't make Kanidm ask for consent on every login
      extraConfig = {
        code-challenge-method = "S256"; # PKCE, which Kanidm requires
        skip-provider-button = true; # go straight to Kanidm instead of a "Sign in" page
        provider-display-name = "Kanidm";
      };
    };
    services.kanidm.provision.systems.oauth2.copyparty = {
      displayName = "Copyparty";
      originUrl = "https://files.${cfg.domain}/oauth2/callback";
      originLanding = "https://files.${cfg.domain}/";
      basicSecretFile = config.age.secrets.kanidm-oauth-copyparty.path;
      preferShortUsername = true; # preferred_username = "pgattic", matching the copyparty accounts
      scopeMaps.copyparty_users = [ "openid" "email" "profile" ];
    };
    age.secrets.kanidm-oauth-copyparty = {
      file = ../../../secrets/kanidm-oauth-copyparty.age;
      owner = "kanidm"; group = "kanidm"; mode = "0400"; # oauth2-proxy reads it via LoadCredential
    };
    age.secrets.oauth2-proxy-env = {
      file = ../../../secrets/oauth2-proxy-env.age;
      owner = "root"; group = "root"; mode = "0400";
    };

    services.nginx.virtualHosts."files.${cfg.domain}" = let
      copyparty = "http://127.0.0.1:${builtins.toString port}";
      oauth2Proxy = config.services.oauth2-proxy.httpAddress;
      common = ''
        client_max_body_size 50000M;
        proxy_read_timeout   600s;
        proxy_send_timeout   600s;
        send_timeout         600s;
      '';
    in {
      enableACME = true;
      forceSSL = true;
      locations = {
        "/" = {
          proxyPass = copyparty;
          proxyWebsockets = true;
          extraConfig = common + ''
            auth_request /oauth2/auth;
            # Kanidm username for copyparty's idp-h-usr (always set here, so clients can't forge it)
            auth_request_set $idp_user $upstream_http_x_auth_request_preferred_username;
            proxy_set_header X-Idp-User $idp_user;
            auth_request_set $auth_cookie $upstream_http_set_cookie;
            add_header Set-Cookie $auth_cookie;
            # No Kanidm session (401), or oauth2-proxy down (500): fall through to plain copyparty
            error_page 401 500 = @copyparty;
          '';
        };
        "@copyparty" = {
          proxyPass = copyparty;
          proxyWebsockets = true;
          extraConfig = common + ''
            proxy_set_header X-Idp-User ""; # strips any client-supplied value
          '';
        };
        "= /sso".return = "302 /oauth2/start?rd=%2F";
        "/oauth2/" = {
          proxyPass = oauth2Proxy;
          extraConfig = ''
            proxy_set_header X-Scheme                $scheme;
            proxy_set_header X-Auth-Request-Redirect $scheme://$host$request_uri;
          '';
        };
        "= /oauth2/auth" = {
          proxyPass = "${oauth2Proxy}/oauth2/auth";
          extraConfig = ''
            internal;
            proxy_set_header X-Scheme $scheme;
            proxy_pass_request_body off;
            proxy_set_header Content-Length "";
          '';
        };
      };
    };
  };
}
