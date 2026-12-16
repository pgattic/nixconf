{ self, ... }: let
  port = 2292;
  host = "files.${self.lib.server.domain}";
  authHost = "auth.${self.lib.server.domain}";
  stateDir = "/var/lib/filebrowser-quantum";
in {
  # FileBrowser Quantum at https://files.<domain> (replaced copyparty, which is kept LAN-only at
  # https://copyparty.<domain> for now as a fallback; see copyparty.nix).
  # nixpkgs' services.filebrowser is the original FileBrowser (different config), so this is a
  # plain systemd service. Logins: password (built-in admin; its first random password is printed
  # once in `journalctl -u filebrowser-quantum`) and Kanidm (only the `filebrowser_users` group).
  #
  # Password users are declared in `users` below and (re)applied on every start with the same
  # passwords as their copyparty accounts, so changes made in the UI are reset on restart.
  # Removing someone here does NOT delete their account (no CLI for that); remove it in the UI.
  #
  # Which sources each account has (and full permissions on them) is declared by the `allow` lists
  # below and written into every account on each start, so source edits made in the UI are reset
  # too. Everyone in `family` also gets the share permission (share links). FileBrowser's CLI can't assign sources, so this updates its database directly with sqlite
  # (before the server opens it); recheck that step when upgrading FileBrowser. A source an account
  # doesn't have is neither listed nor reachable for it. Someone's very first Kanidm login creates
  # an account without sources; they appear after the next restart of the service.
  flake.nixosModules.filebrowser-quantum = { config, lib, pkgs, ... }: let
    paths = self.lib.server.paths;
    # Our own build (parts/packages/_pkgs): nixpkgs is still on 2.0.2, without the new editor and
    # without the security fixes in 2.2.1
    package = self.packages.${pkgs.stdenv.hostPlatform.system}.filebrowser-quantum;
    exe = "${package}/bin/filebrowser-quantum";

    # Each account has exactly one login method, so anyone who signs in with Kanidm (the
    # `filebrowser_users` group) must NOT be listed here: `user set` would turn their account into
    # a password account and Kanidm logins would fail with "invalid login method". Every other
    # account in the `allow` lists below is switched to Kanidm login on start (see sourceScopesSql),
    # so moving someone to Kanidm is: add them to `filebrowser_users`, remove them here.
    # pgattic gets admin from the `admins` group (adminGroup below).
    users = {
      rgattic = { passwordSecret = "copyparty-rgattic"; };
      jstucor = { passwordSecret = "copyparty-jstucor"; };
    };

    # Mirrors copyparty's volumes (copyparty.nix). Only the listed users have a source, with full
    # access (like copyparty's `A`); the built-in `admin` account gets all of them.
    # Not carried over: copyparty's read-only `guest` account (FileBrowser can't declare per-user
    # read-only access; use a share link instead).
    family = [ "jstucor" "pgattic" "rgattic" "skylar" ];
    sources = [
      { name = "pgattic"; path = "${paths.store}/pgattic"; allow = [ "pgattic" ]; }
      { name = "skylar"; path = "${paths.store}/skylar"; allow = [ "skylar" ]; }
      { name = "roms"; path = "${paths.media}/roms"; allow = [ "pgattic" ]; }
      { name = "family"; path = "${paths.store}/family"; allow = [ "pgattic" "skylar" ]; }
      { name = "shared"; path = "${paths.store}/files/shared"; allow = family; }
      { name = "corless-archive"; path = "${paths.store}/corless-archive"; allow = family; }
    ];
    fullPermissions = { view = true; download = true; modify = true; delete = true; create = true; };

    # Every account named in an `allow` list (plus `admin`) gets exactly its sources. Accounts that
    # don't exist yet (e.g. before someone's first Kanidm login) are simply not matched.
    accounts = lib.unique ([ "admin" ] ++ lib.concatMap (s: s.allow) sources);
    sourcesOf = account: builtins.filter (s: account == "admin" || builtins.elem account s.allow) sources;
    sqlString = s: "'${lib.replaceStrings [ "'" ] [ "''" ] s}'";
    sourceScopesSql = pkgs.writeText "filebrowser-source-scopes.sql" (''
      BEGIN;
    '' + lib.concatMapStrings (account: let
      scopes = map (s: { inherit (s) path; scope = "/"; permissions = fullPermissions; }) (sourcesOf account);
      paths = sqlString (builtins.toJSON (map (s: s.path) (sourcesOf account)));
      links = "json_each(users.user_data, '$.settings.sidebarLinks')";
      isSource = "json_extract(value, '$.category') = 'source'";
    in lib.optionalString (account != "admin" && !(users ? ${account})) ''
      -- Not a password user: make it a Kanidm account (and drop any old password hash)
      UPDATE users SET user_data = json_remove(json_set(user_data, '$.loginMethod', 'oidc'), '$.password')
        WHERE username = ${sqlString account} AND json_extract(user_data, '$.loginMethod') != 'oidc';
    '' + ''
      UPDATE users SET user_data = json_remove(
          json_set(user_data, '$.backendScopes', json(${sqlString (builtins.toJSON scopes)})),
          '$.declinedDefaultSources')
        WHERE username = ${sqlString account};
    '' + lib.optionalString (builtins.elem account family) ''
      -- Family may create share links (FileBrowser's default for non-admins is no)
      UPDATE users SET user_data = json_set(user_data, '$.share', json('true'))
        WHERE username = ${sqlString account};
    '' + ''
      -- Sidebar: drop links to sources the account doesn't have (they'd show grayed out) and
      -- append links for the ones it's missing; other links are kept in their order.
      UPDATE users SET user_data = json_set(user_data, '$.settings.sidebarLinks', (
          SELECT json_group_array(json(link)) FROM (
            SELECT key AS pos, value AS link FROM ${links}
              WHERE NOT ${isSource} OR json_extract(value, '$.sourceName') IN (SELECT value FROM json_each(${paths}))
            UNION ALL
            SELECT 1000000 + key, json_object('name', ''', 'category', 'source', 'target', '/', 'icon', ''', 'sourceName', value)
              FROM json_each(${paths})
              WHERE value NOT IN (SELECT json_extract(value, '$.sourceName') FROM ${links} WHERE ${isSource})
            ORDER BY pos)))
        WHERE username = ${sqlString account};
    '') accounts + ''
      COMMIT;
    '');

    settings = {
      http = {
        inherit port;
        listen = "127.0.0.1";
        externalUrl = "https://${host}";
        trustProxyHeaders = true; # OIDC redirect URL comes from nginx's Host/X-Forwarded-Proto
        # Only nginx may set X-Forwarded-For. Without this every client looks like 127.0.0.1, so
        # the login lockout (per IP + username) would let anyone lock real users out.
        trustedProxies = [ "127.0.0.1/32" "::1/128" ];
        # Where the office editor reaches FileBrowser's WOPI API (directly, not through nginx)
        internalUrl = "http://127.0.0.1:${toString port}";
      };
      # Documents open in Collabora Online (collabora.nix): the browser loads the editor from its
      # public URL, FileBrowser talks to it on localhost
      integrations.office = {
        product = "collabora";
        url = "https://office.${self.lib.server.domain}";
        internalUrl = "http://127.0.0.1:9980";
      };
      server = {
        database.path = "${stateDir}/database.sqlite";
        cacheDir = "/var/cache/filebrowser-quantum";
        disableUpdateCheck = true;
        sources = map (s: {
          inherit (s) path name;
          config = {
            defaultEnabled = false; # sources are assigned per account (see sourceScopesSql)
            # copyparty's private index/history folders (owned by copyparty, unreadable here)
            rules = [ { folderName = ".hist"; } ];
            # Used when a source is added to an account in the UI (the built-in default is read-only)
            defaultPermissions = fullPermissions // { configured = true; };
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
      # FileBrowser checks its OIDC provider on every start (`user set` included) and exits if it
      # can't reach it, so start after Kanidm and nginx (auth.<domain> goes through nginx)
      after = [ "network.target" "zfs-mount.service" "kanidm.service" "nginx.service" ];
      requires = [ "zfs-mount.service" ];
      path = [ pkgs.ffmpeg-headless ]; # video thumbnails/previews
      # Apply declared users and their sources before the server opens the database.
      # (`user set` only reads a piped password when --no-input is NOT given.)
      preStart = ''
        # Kanidm can take a moment to answer after (re)starting, e.g. when a rebuild restarts it
        # at the same time; wait up to a minute (then carry on, and fail as before if it's down)
        for _ in $(seq 60); do
          ${pkgs.curl}/bin/curl --silent --fail --max-time 5 --output /dev/null \
            https://${authHost}/oauth2/openid/filebrowser/.well-known/openid-configuration && break
          sleep 1
        done
      '' + lib.concatStrings (
        lib.mapAttrsToList (name: u: ''
          printf '%s\n' "$(cat "$CREDENTIALS_DIRECTORY/pw-${name}")" \
            | ${exe} user set ${name} ${lib.optionalString (u.admin or false) "--admin"} --password -c ${configFile}
        '') users
      ) + ''
        ${pkgs.sqlite}/bin/sqlite3 -bail ${stateDir}/database.sqlite < ${sourceScopesSql}
      '';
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
      imageFile = "${package.frontend}/img/icons/favicon.svg"; # app icon on Kanidm's apps page
      originUrl = "https://${host}/api/auth/oidc/callback";
      originLanding = "https://${host}/api/auth/oidc/login"; # straight into the Kanidm login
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
      enableACME = true;
      forceSSL = true;
      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString port}";
        proxyWebsockets = true;
        extraConfig = ''
          client_max_body_size 50000M;
          proxy_read_timeout   600s;
          proxy_send_timeout   600s;
          send_timeout         600s;
        '';
      };
    };
  };
}
