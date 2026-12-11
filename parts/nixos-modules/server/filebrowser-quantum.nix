{ self, ... }: let
  port = 2292;
  host = "browse.${self.lib.server.domain}";
  authHost = "auth.${self.lib.server.domain}";
  lanCidr = "192.168.1.0/24";
  stateDir = "/var/lib/filebrowser-quantum";
in {
  # FileBrowser Quantum (trial), LAN-only at https://browse.<domain>.
  # nixpkgs' services.filebrowser is the original FileBrowser (different config), so this is a
  # plain systemd service. Logins: password (built-in admin; its first random password is printed
  # once in `journalctl -u filebrowser-quantum`) and Kanidm (only the `filebrowser_users` group).
  #
  # Password users are declared in `users` below and (re)applied on every start with the same
  # passwords as their copyparty accounts, so changes made in the UI are reset on restart.
  # Removing someone here does NOT delete their account (no CLI for that); remove it in the UI.
  # Per-source permissions are fixed when an account is created (see defaultPermissions), so
  # existing accounts are changed in the UI, or deleted from the database and recreated on restart.
  # Sources are hidden from everyone but their `allow` users (denyByDefault + allow rules). Removing
  # a user from `allow` does NOT remove the existing rule; do that in the UI (Settings -> Access).
  flake.nixosModules.filebrowser-quantum = { config, lib, pkgs, ... }: let
    paths = self.lib.server.paths;
    # Our own 2.1 build (parts/packages/_pkgs); nixpkgs is still on 2.0.2, without the new editor
    package = self.packages.${pkgs.stdenv.hostPlatform.system}.filebrowser-quantum;
    exe = "${package}/bin/filebrowser-quantum";

    # Each account has exactly one login method, so anyone who signs in with Kanidm (the
    # `filebrowser_users` group) must NOT be listed here: `user set` would turn their account into
    # a password account and Kanidm logins would fail with "invalid login method". pgattic is
    # Kanidm-only and gets admin from the `admins` group (adminGroup below).
    users = {
      skylar = { passwordSecret = "copyparty-skylar"; };
      rgattic = { passwordSecret = "copyparty-rgattic"; };
      jstucor = { passwordSecret = "copyparty-jstucor"; };
    };

    # Mirrors copyparty's volumes (copyparty.nix). Every source is deny-by-default and only the
    # listed users can see it; everyone listed gets full access (like copyparty's `A`).
    # Not carried over: copyparty's read-only `guest` account (FileBrowser can't declare per-user
    # read-only access; use a share link instead) and cookbook's no-indexing flag.
    family = [ "jstucor" "pgattic" "rgattic" "skylar" ];
    sources = [
      { name = "pgattic"; path = "${paths.store}/pgattic"; allow = [ "pgattic" ]; }
      { name = "skylar"; path = "${paths.store}/skylar"; allow = [ "skylar" ]; }
      { name = "cookbook"; path = "${paths.store}/cookbook"; allow = [ "pgattic" "skylar" ]; }
      { name = "roms"; path = "${paths.media}/roms"; allow = [ "pgattic" ]; }
      { name = "family"; path = "${paths.store}/family"; allow = [ "pgattic" "skylar" ]; }
      { name = "shared"; path = "${paths.store}/files/shared"; allow = family; }
      { name = "corless-archive"; path = "${paths.store}/corless-archive"; allow = family; }
    ];
    settings = {
      http = {
        inherit port;
        listen = "127.0.0.1";
        externalUrl = "https://${host}";
        trustProxyHeaders = true; # OIDC redirect URL comes from nginx's Host/X-Forwarded-Proto
      };
      server = {
        database.path = "${stateDir}/database.sqlite";
        cacheDir = "/var/cache/filebrowser-quantum";
        disableUpdateCheck = true;
        sources = map (s: {
          inherit (s) path name;
          config = {
            defaultEnabled = true;
            denyByDefault = true;
            # copyparty's private index/history folders (owned by copyparty, unreadable here)
            rules = [ { folderName = ".hist"; } ];
            # Template for each user's permissions on this source, copied into the user when it's
            # created (the built-in default is read-only). Changing it doesn't touch existing users.
            defaultPermissions = {
              view = true; download = true; modify = true; delete = true; create = true;
              configured = true;
            };
          };
        }) sources;
        # FileBrowser sets modes itself (default 644/755, ignoring UMask); keep the folders shared
        # with copyparty group-writable, and setgid so new files stay in copypartyaccess.
        filesystem = {
          createFilePermission = "664";
          createDirectoryPermission = "2775";
        };
      };
      # FileBrowser rejects unknown keys, so check config changes against the binary in use.
      auth.methods = {
        password = {
          enabled = true;
          signup = false;
          adminUsername = "admin";
        };
        oidc = {
          enabled = true;
          clientId = "filebrowser";
          # clientSecret comes from FILEBROWSER_OIDC_CLIENT_SECRET (see the service below)
          issuerUrl = "https://${authHost}/oauth2/openid/filebrowser";
          scopes = "openid email profile groups";
          userIdentifier = "preferred_username";
          groupsClaim = "groups";
          adminGroup = "admins@${authHost}"; # Kanidm's groups claim uses name@domain
        };
      };
    };
    configFile = (pkgs.formats.yaml { }).generate "filebrowser-quantum.yaml" settings;
  in {
    users.users.filebrowser = {
      isSystemUser = true;
      group = "filebrowser";
      extraGroups = [ "copypartyaccess" ]; # same file permissions as copyparty
    };
    users.groups.filebrowser = { };

    systemd.services.filebrowser-quantum = {
      description = "FileBrowser Quantum";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" "zfs-mount.service" ];
      requires = [ "zfs-mount.service" ];
      path = [ pkgs.ffmpeg-headless ]; # video thumbnails/previews
      # Apply declared users and source rules before the server opens the database.
      # (`user set` only reads a piped password when --no-input is NOT given.)
      preStart = lib.concatStringsSep "\n" (
        lib.mapAttrsToList (name: u: ''
          printf '%s\n' "$(cat "$CREDENTIALS_DIRECTORY/pw-${name}")" \
            | ${exe} user set ${name} ${lib.optionalString (u.admin or false) "--admin"} --password -c ${configFile}
        '') users
        ++ lib.concatMap (s: map (user: ''
          # Fails with "already exists" once the rule is in place, which is fine
          ${exe} set rule -s ${s.name} -p / -r user -v ${user} --allow -c ${configFile} --no-input \
            || echo "rule for ${user} on ${s.name} already present (or failed)"
        '') (s.allow or [ ])) sources
      );
      script = ''
        FILEBROWSER_OIDC_CLIENT_SECRET="$(cat "$CREDENTIALS_DIRECTORY/oidc-secret")"
        export FILEBROWSER_OIDC_CLIENT_SECRET
        exec ${exe} -c ${configFile}
      '';
      serviceConfig = {
        User = "filebrowser";
        Group = "filebrowser";
        StateDirectory = "filebrowser-quantum";
        CacheDirectory = "filebrowser-quantum";
        WorkingDirectory = stateDir;
        LoadCredential = [ "oidc-secret:${config.age.secrets.kanidm-oauth-filebrowser.path}" ]
          ++ lib.mapAttrsToList (name: u: "pw-${name}:${config.age.secrets.${u.passwordSecret}.path}") users;
        UMask = "0002"; # keep new files group-writable, like copyparty
        Restart = "on-failure";
        # Sandboxing: only the served folders (and its own state) are writable
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ReadWritePaths = map (s: s.path) sources;
      };
    };

    services.kanidm.provision.systems.oauth2.filebrowser = {
      displayName = "FileBrowser";
      originUrl = "https://${host}/api/auth/oidc/callback";
      originLanding = "https://${host}/";
      basicSecretFile = config.age.secrets.kanidm-oauth-filebrowser.path;
      preferShortUsername = true;
      allowInsecureClientDisablePkce = true; # Quantum 2.0.2 doesn't send PKCE
      scopeMaps.filebrowser_users = [ "openid" "email" "profile" "groups" ];
    };
    age.secrets.kanidm-oauth-filebrowser = {
      file = ../../../secrets/kanidm-oauth-filebrowser.age;
      owner = "kanidm"; group = "kanidm"; mode = "0400"; # the service reads it via LoadCredential
    };

    services.nginx.virtualHosts.${host} = {
      enableACME = true; # the ACME challenge location stays reachable from the internet
      forceSSL = true;
      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString port}";
        proxyWebsockets = true;
        extraConfig = ''
          # LAN only. LAN devices using the public name are hairpinned by the router and arrive
          # from 192.168.1.1, so they're covered too.
          allow ${lanCidr};
          deny all;

          client_max_body_size 50000M;
          proxy_read_timeout   600s;
          proxy_send_timeout   600s;
          send_timeout         600s;
        '';
      };
    };
  };
}
