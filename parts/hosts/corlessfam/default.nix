{ inputs, self, withSystem, ... }: {
  flake.nixosConfigurations.corlessfam = withSystem "x86_64-linux" ({ self', ... }: inputs.nixpkgs.lib.nixosSystem {
    modules = [
      ./_hardware.nix
      inputs.self.nixosModules.new-default
      inputs.self.nixosModules.agenix
      inputs.self.nixosModules.backup
      inputs.self.nixosModules.alerts
      inputs.self.nixosModules.dynamic-dns
      inputs.self.nixosModules.nginx
      # inputs.self.nixosModules.luanti-server
      # inputs.self.nixosModules.minecraft-java-server
      inputs.self.nixosModules.jellyfin
      inputs.self.nixosModules.immich
      # inputs.self.nixosModules.firefly
      inputs.self.nixosModules.audiobookshelf
      inputs.self.nixosModules.copyparty
      inputs.self.nixosModules.filebrowser-quantum
      inputs.self.nixosModules.collabora
      inputs.self.nixosModules.vaultwarden
      inputs.self.nixosModules.wireguard
      inputs.self.nixosModules.qbittorrent
      inputs.self.nixosModules.cookbook
      inputs.self.nixosModules.forgejo
      inputs.self.nixosModules.kanidm
      # inputs.self.nixosModules.traccar
      inputs.self.nixosModules.barp
      inputs.self.nixosModules.yubal
      inputs.self.nixosModules.scripguessr
      inputs.self.nixosModules.tv-kiosk
      # inputs.self.nixosModules.ollama

      ({ config, lib, pkgs, ... }: {
        boot.binfmt.emulatedSystems = [ "aarch64-linux" ];
        boot.supportedFilesystems = [ "zfs" ];
        boot.zfs.extraPools = [ "tank" ]; # Automatic mounting
        services.zfs.autoScrub.enable = true;
        boot.zfs.forceImportRoot = false; # Will be the default setting soon

        # ROMs for emulators on the TV (tv-kiosk): shows up read-only as "ROMs" on Android's internal
        # storage. A boot-time bind mount isn't enough: Android's vold non-recursively binds
        # /data/media to /mnt/pass_through (which the storage FUSE layer reads), dropping nested
        # mounts. Those binds share a peer group with the host, though, so a mount made *after*
        # Android boots propagates in. Re-mount whenever a (new) Android session can't see the ROMs.
        systemd.services.tv-roms = let
          waydroid = config.virtualisation.waydroid.package;
        in {
          description = "Expose /tank/media/roms to Android's storage";
          wantedBy = [ "multi-user.target" ];
          after = [ "zfs-mount.service" "waydroid-container.service" ];
          requires = [ "zfs-mount.service" ];
          path = [ waydroid pkgs.lxc pkgs.util-linux pkgs.coreutils ];
          serviceConfig.Restart = "always";
          script = ''
            target=/home/tv/.local/share/waydroid/data/media/0/ROMs
            while sleep 10; do
              # `waydroid shell` hangs on a frozen container (e.g. while WheelWizard runs)
              [ "$(lxc-info -P /var/lib/waydroid/lxc -n waydroid -sH 2>/dev/null)" = RUNNING ] || continue
              [ "$(waydroid shell -- getprop sys.boot_completed 2>/dev/null)" = 1 ] || continue
              [ -n "$(waydroid shell -- ls /mnt/pass_through/0/emulated/0/ROMs 2>/dev/null)" ] && continue
              echo "Android can't see the ROMs; re-mounting"
              umount "$target" 2>/dev/null || true
              mkdir -p "$target"
              mount --bind -o ro /tank/media/roms "$target"
            done
          '';
        };

        networking.hostId = "6e005e0f"; # head -c 8 /etc/machine-id
        networking.hostName = "corlessfam";
        system.stateVersion = "25.05";

        nix.settings = {
          max-jobs = lib.mkDefault 4;
          trusted-users = lib.mkAfter [ "nixbuilder" ];
        };

        users = {
          groups.nixbuilder = {};
          users = {
            nixbuilder = {
              isSystemUser = true;
              group = "nixbuilder";
              home = "/var/lib/nixbuilder";
              createHome = true;
              shell = pkgs.bashInteractive; # sshd runs the forced command below through this shell
              # Builder keys can only talk to the Nix daemon (what `ssh-ng://` remote builds use):
              # no shell, port/agent/X11 forwarding or PTY. nixbuilder is still a trusted Nix user,
              # so a builder key still effectively has root through the daemon; keep them root-only.
              openssh.authorizedKeys.keys = map
                (key: ''restrict,command="${config.nix.package}/bin/nix-daemon --stdio" ${key}'')
                self.lib.keys.builder;
            };
            pgattic = {
              openssh.authorizedKeys.keys = self.lib.keys.ssh;
              packages = [
                pkgs.smartmontools # Used for hard drive SMART tests (`sudo smartctl -x /dev/sdX`)
                # pkgs.waypipe
                pkgs.codex
                pkgs.claude-code
                pkgs.herdr
                pkgs.gh
              ];
            };
          };
        };

        nixconf.desktop.enable = false;

        services = {
          openssh = {
            enable = true;
            settings = { # Keys only (see users.users.*.openssh.authorizedKeys)
              PasswordAuthentication = false;
              KbdInteractiveAuthentication = false;
              PermitRootLogin = "no";
            };
          };
          # SSH is exposed and gets constant password-guessing bots; the sshd jail is on by default.
          # Repeat offenders get exponentially longer bans (1d, 2d, 4d, ... up to a week).
          fail2ban = {
            enable = true;
            bantime = "1d";
            ignoreIP = [ "192.168.1.0/24" ]; # never lock out the LAN
            bantime-increment = {
              enable = true;
              maxtime = "168h";
              overalljails = true;
            };
          };
          smartd.enable = true; # added alongside `smartmontools` package

          # The TV speaker (a guitar amp) only plays the left channel, so downmix everything to
          # mono and send it to both channels. As a WirePlumber smart filter it sits in front of
          # whatever the default output is (see tv-kiosk's HDMI priorities) and is never chosen
          # as the default itself. Remove when using a real stereo speaker.
          pipewire.extraConfig.pipewire."60-tv-mono" = {
            "context.modules" = [{
              name = "libpipewire-module-loopback";
              args = {
                "node.description" = "Mono downmix";
                "capture.props" = {
                  "node.name" = "tv_mono_input";
                  "media.class" = "Audio/Sink";
                  "audio.position" = [ "MONO" ];
                  "filter.smart" = true;
                  "filter.smart.name" = "tv-mono";
                };
                "playback.props" = {
                  "node.name" = "tv_mono_output";
                  "audio.position" = [ "MONO" ]; # upmixed to FL+FR by the output's channel mixer
                  "node.passive" = true;
                };
              };
            }];
          };

          nginx = {
            virtualHosts = {
              "corlessfamily.net" = {
                enableACME = true;
                forceSSL = true;
                serverAliases = [ "www.corlessfamily.net" ];
                root = "/tank/media/home/public";
              };
            };
          };
        };
      })
    ];
  });
}
