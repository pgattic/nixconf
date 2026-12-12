{ self, ... }: {
  flake.nixosModules.yubal = { ... }: let
    port = 6767;
    lanCidr = "192.168.1.0/24";
    serverIp = "192.168.1.2"; # DHCP reservation on the router
    # Fixed ids for the container (PUID/PGID). Must not collide with ids NixOS already handed out
    # automatically (987 did: it was audiobookshelf's uid and jellyfin's gid).
    uid = 950;
    gid = 950;
  in {
    virtualisation.podman.enable = true;
    virtualisation.oci-containers.backend = "podman";

    users.groups.yubal.gid = gid;
    users.users.yubal = {
      isSystemUser = true;
      group = "yubal";
      uid = uid;
      extraGroups = [ "media" ];
    };

    virtualisation.oci-containers.containers.yubal = {
      # Pinned (tag + digest), so a new or compromised upstream push is never deployed on its own.
      # To update: pick a release (github.com/guillevc/yubal/releases) and get its digest with
      #   nix run nixpkgs#skopeo -- inspect --format "{{.Digest}}" docker://ghcr.io/guillevc/yubal:<version>
      image = "ghcr.io/guillevc/yubal:0.10.0@sha256:1447663d19eb69e4c6c6d274e979a99c4013a7d0a7666ca1bf2127612cd639eb";
      autoStart = true;
      # Podman forwards published ports with its own nftables rules, which skip the LAN-only rule
      # below, so publish on the server's LAN address only (not on every interface).
      ports = [ "${serverIp}:${toString port}:${toString port}" ];
      volumes = [
        "${self.lib.server.paths.media}/music:/app/data"
        "${self.lib.server.paths.appdata}/yubal:/app/config"
      ];
      environment = {
        PUID = toString uid;
        PGID = toString gid;
        YUBAL_HOST = "0.0.0.0";
        YUBAL_PORT = toString port;
        YUBAL_TZ = self.lib.general.time-zone;
        YUBAL_AUDIO_FORMAT = "opus";
        YUBAL_SCHEDULER_CRON = "0 3 * * *";
        YUBAL_DOWNLOAD_UGC = "false";
      };
    };

    systemd.tmpfiles.rules = [
      "d ${self.lib.server.paths.appdata}/yubal 0750 yubal yubal -"
      "z ${self.lib.server.paths.media}/music 2775 root media - -"
    ];

    networking.firewall.extraInputRules = ''
      ip saddr ${lanCidr} tcp dport ${toString port} accept
    '';
  };
}
