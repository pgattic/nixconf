{ self, ... }: let
  port = 2586;
  host = "ntfy.${self.lib.server.domain}";
  topic = "corlessfam-alerts";
in {
  # Push notifications to your phone through our own ntfy server (https://ntfy.<domain>) when
  # something goes wrong:
  #   - any systemd service fails (backups, sanoid, ZFS scrub, web apps, ...)
  #   - smartd sees a disk problem
  #   - ZFS (ZED) reports a pool problem (device errors, degraded pool, scrub errors, ...)
  #
  # ntfy denies everything by default. Its accounts come from secrets/ntfy-env.age (an
  # EnvironmentFile; `agenix -e ntfy-env.age` in secrets/ to change them):
  #   pgattic  read-only on the alerts topic; the phone logs in with it (password in that file's
  #            first line)
  #   alerts   write-only, used by the scripts below via a token (secrets/ntfy-alerts-token.age,
  #            which must match NTFY_AUTH_TOKENS)
  # Phone: in the ntfy app, add the server https://ntfy.<domain>, log in, and subscribe to
  # "corlessfam-alerts".
  # Send a test alert:  sudo systemctl start notify-failure@alert-test.service
  flake.nixosModules.alerts = { config, lib, pkgs, ... }: let
    hostName = config.networking.hostName;

    # ntfy-send [title] [priority] [tags] < message
    # Posts straight to ntfy on localhost, so alerts don't depend on DNS, nginx or the internet;
    # the phone picks them up whenever it can reach the server.
    ntfySend = pkgs.writeShellApplication {
      name = "ntfy-send";
      runtimeInputs = [ pkgs.curl pkgs.coreutils ];
      text = ''
        title=''${1:-"${hostName}"}
        priority=''${2:-default}
        tags=''${3:-}
        token=$(cat "''${NTFY_TOKEN_FILE:-${config.age.secrets.ntfy-alerts-token.path}}")
        url=''${NTFY_URL:-"http://127.0.0.1:${toString port}/${topic}"}
        # ntfy turns long messages into attachments; keep them readable in the notification
        body=$(head -c 3500)
        curl --silent --show-error --fail --max-time 30 \
          --retry 5 --retry-delay 10 --retry-all-errors \
          -H "Authorization: Bearer $token" \
          -H "Title: $title" -H "Priority: $priority" -H "Tags: $tags" \
          --data-binary "''${body:-(no details)}" "$url" > /dev/null
      '';
    };

    # sendmail stand-in for smartd and ZED: reads a mail (headers, blank line, body) on stdin
    # and sends it as a high-priority alert, using the Subject as the title
    ntfySendmail = pkgs.writeShellApplication {
      name = "ntfy-sendmail";
      runtimeInputs = [ ntfySend ];
      text = ''
        subject="${hostName}: disk/pool alert"
        while IFS= read -r line; do
          [ -z "$line" ] && break
          case "$line" in
            Subject:*) subject="${hostName}: ''${line#Subject: }" ;;
          esac
        done
        ntfy-send "$subject" high warning
      '';
    };

    notifyFailure = pkgs.writeShellApplication {
      name = "notify-failure";
      runtimeInputs = [ ntfySend pkgs.systemd pkgs.coreutils ];
      text = ''
        unit=$1
        journalctl --unit "$unit" --lines 15 --no-pager --output cat 2>/dev/null \
          | ntfy-send "${hostName}: $unit failed" high rotating_light
      '';
    };
  in {
    services.ntfy-sh = {
      enable = true;
      environmentFile = config.age.secrets.ntfy-env.path; # NTFY_AUTH_USERS/TOKENS/ACCESS
      settings = {
        base-url = "https://${host}";
        listen-http = "127.0.0.1:${toString port}";
        behind-proxy = true; # real client IPs (for its rate limiting) from nginx's X-Forwarded-For
        auth-default-access = "deny-all";
        enable-login = true; # web app login
        require-login = true;
        enable-signup = false;
      };
    };
    age.secrets.ntfy-env = {
      file = ../../../secrets/ntfy-env.age;
      owner = "root"; group = "root"; mode = "0400"; # read by systemd (EnvironmentFile)
    };
    age.secrets.ntfy-alerts-token = {
      file = ../../../secrets/ntfy-alerts-token.age;
      owner = "root"; group = "root"; mode = "0400";
    };

    services.nginx.virtualHosts.${host} = {
      enableACME = true;
      forceSSL = true;
      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString port}";
        proxyWebsockets = true;
        # Phones keep a subscription open for instant delivery (ntfy's recommended settings)
        extraConfig = ''
          proxy_buffering off;
          proxy_request_buffering off;
          proxy_redirect off;
          proxy_connect_timeout 3m;
          proxy_send_timeout 3m;
          proxy_read_timeout 3m;
          client_max_body_size 0;
        '';
      };
    };

    # Every service gets OnFailure=notify-failure@<its name> (a drop-in for all units of type
    # .service), except the notifier itself, so a failed alert can't trigger another one.
    systemd.packages = [
      (pkgs.writeTextDir "lib/systemd/system/service.d/10-notify-failure.conf" ''
        [Unit]
        OnFailure=notify-failure@%N.service
      '')
      (pkgs.writeTextDir "lib/systemd/system/notify-failure@.service.d/50-no-recursion.conf" ''
        [Unit]
        OnFailure=
      '')
    ];
    systemd.services."notify-failure@" = {
      description = "Send an ntfy alert that %i failed";
      after = [ "ntfy-sh.service" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "-${lib.getExe notifyFailure} %i"; # "-": never fails itself
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        NoNewPrivileges = true;
      };
    };

    services.smartd.notifications = {
      mail = {
        enable = true;
        mailer = lib.getExe ntfySendmail;
      };
      wall.enable = false;
    };

    services.zfs.zed.settings = {
      ZED_EMAIL_ADDR = [ "root" ]; # unused, but ZED only notifies when it's set
      ZED_EMAIL_PROG = lib.getExe ntfySendmail;
      ZED_EMAIL_OPTS = "@ADDRESS@"; # no @SUBJECT@: ZED then puts a Subject header in the message
      ZED_NOTIFY_VERBOSE = false; # only problems, not every finished scrub
    };
  };
}
