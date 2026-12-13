{ self, ... }: let
  port = 8222;
  host = "vault.${self.lib.server.domain}";
  # Vaultwarden's data lives in /var/lib/vaultwarden (fixed by the NixOS module), which the
  # backups don't cover. A consistent copy (SQLite .backup + attachments, keys) is made here
  # every hour, so sanoid snapshots it and restic takes it offsite (backup.nix).
  backupDir = "${self.lib.server.paths.appdata}/vaultwarden";
in {
  # Vaultwarden (a Bitwarden-compatible password manager server) at https://vault.<domain>.
  # Use it with the official Bitwarden apps and browser extension: choose "self-hosted" and
  # enter the server URL. Each device keeps an encrypted copy of the vault, so it can still be
  # unlocked (read-only) while the server is down.
  #
  # Deliberately NOT signed in through Kanidm: the vault must not depend on another service,
  # and the master password is what encrypts it. Keep these somewhere that doesn't depend on
  # this server (paper, an offline copy): the master password, the restic password and B2
  # login (backup.nix), the age/SSH keys for agenix, and the domain registrar/DNS and email
  # logins.
  #
  # Accounts: sign-ups are closed. Invite people from the admin page (https://vault.<domain>/admin,
  # LAN only), then they create their account on the normal sign-up page with that email.
  # There's no mail server, so invitations aren't emailed: tell them yourself. Email-based
  # features (email 2FA, verification, "new login" mails) are unavailable; use an authenticator
  # app or passkey for two-step login.
  #
  # The admin token is a hash in secrets/vaultwarden-env.age (an EnvironmentFile with
  # ADMIN_TOKEN='$argon2id$...'); ~/vaultwarden-admin-token.sh makes it from a password.
  flake.nixosModules.vaultwarden = { config, lib, pkgs, ... }: {
    services.vaultwarden = {
      enable = true;
      domain = host;
      configureNginx = true; # proxy + websocket notifications; TLS and extras below
      inherit backupDir;
      environmentFile = [ config.age.secrets.vaultwarden-env.path ];
      config = {
        ROCKET_PORT = port;
        SIGNUPS_ALLOWED = false;
        INVITATIONS_ALLOWED = true; # only invited emails may sign up (and org invites)
        SIGNUPS_VERIFY = false; # no mail server
        SHOW_PASSWORD_HINT = false; # hints would otherwise be shown on the page, unauthenticated
        PASSWORD_HINTS_ALLOWED = false;
        IP_HEADER = "X-Real-IP"; # set by nginx (recommendedProxySettings); for logs and fail2ban
        LOG_LEVEL = "warn"; # still logs failed logins with the client IP
      };
    };

    age.secrets.vaultwarden-env = {
      file = ../../../secrets/vaultwarden-env.age;
      owner = "vaultwarden"; group = "vaultwarden"; mode = "0400";
    };

    # Hourly instead of the module's nightly 23:00, so a restore loses at most an hour
    systemd.timers.backup-vaultwarden.timerConfig.OnCalendar = "hourly";
    systemd.services.backup-vaultwarden = {
      after = [ "zfs-mount.service" ];
      requires = [ "zfs-mount.service" ];
      serviceConfig = {
        # The copy is the whole vault (encrypted, but still): keep it private. tmpfiles may run
        # before the pool is mounted, so (re)create the folder here, as root ("+").
        ExecStartPre = "+${pkgs.coreutils}/bin/install -d -m 0700 -o vaultwarden -g vaultwarden ${backupDir}";
        UMask = "0077";
      };
    };
    systemd.tmpfiles.settings."10-vaultwarden".${backupDir}.d.mode = lib.mkForce "0700";

    services.nginx.virtualHosts.${host} = {
      enableACME = true;
      locations."/".extraConfig = ''
        client_max_body_size 525M; # attachments and Sends (Vaultwarden's own limit is 500 MB)
      '';
      # The admin page (user invites, settings) only from the LAN. Hairpinned requests from the
      # LAN to the public address also arrive as 192.168.1.1.
      locations."/admin" = {
        proxyPass = "http://vaultwarden";
        extraConfig = ''
          allow 192.168.1.0/24;
          allow 127.0.0.1;
          allow ::1;
          deny all;
        '';
      };
    };

    # Ban IPs that keep failing logins, 2FA codes or the admin token. Vaultwarden logs the client
    # IP itself (from X-Real-IP). LAN clients are exempt (fail2ban ignoreIP).
    # Uses the "vaultwarden" filter that ships with fail2ban, reading the journal instead of
    # the log file it assumes.
    services.fail2ban.jails.vaultwarden = {
      settings = {
        enabled = true;
        backend = "systemd";
        journalmatch = "_SYSTEMD_UNIT=vaultwarden.service";
        port = "http,https";
        maxretry = 5;
        findtime = "10m";
      };
    };
  };
}
