# Turns a (headless) host into an Android TV box: Waydroid running WayDroid-ATV images
# (https://github.com/WayDroid-ATV/waydroid-androidtv-builds), shown full-screen in `cage`
# on an auto-logged-in `tv` user.
#
# First boot downloads the Android TV images (~1-2 GB) via `waydroid-tv-init.service`.
# To re-init (e.g. to switch image channels), run:
#   sudo rm -r /var/lib/waydroid/images && sudo systemctl restart waydroid-tv-init
#
# Installing apps from the host (`waydroid app install` fails silently, so use `pm` directly):
#   sudo install -m644 foo.apk /home/tv/.local/share/waydroid/data/local/tmp/foo.apk
#   sudo waydroid shell -- pm install /data/local/tmp/foo.apk
# Adding an app to Obtainium without typing on the TV:
#   sudo waydroid shell -- am start -a android.intent.action.VIEW -d 'obtainium://add/<repo URL>'
{
  flake.nixosModules.tv-kiosk = { config, pkgs, ... }: let
    waydroid = config.virtualisation.waydroid.package;
    otaBase = "https://waydroid-atv.github.io/ota/a16-tv";

    # `show-full-ui` only blocks when it is the one starting the session, so make sure no stale
    # session exists; otherwise it returns immediately and cage exits.
    session = pkgs.writeShellScript "tv-session" ''
      ${waydroid}/bin/waydroid session stop >/dev/null 2>&1 || true
      ${waydroid}/bin/waydroid show-full-ui
      # Don't let a fast failure loop trip greetd's systemd start limit
      sleep 10
    '';
  in {
    virtualisation.waydroid = {
      enable = true; # Also trusts waydroid0 in the firewall
      # Newer kernels lack legacy ip_tables; the module only picks this automatically when
      # networking.nftables.enable is set
      package = pkgs.waydroid-nftables;
    };

    hardware.graphics = {
      enable = true;
      extraPackages = [ pkgs.intel-media-driver ]; # VA-API for the ATV images' hardware decoding
    };

    # HDMI/DP audio
    security.rtkit.enable = true;
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      pulse.enable = true; # Waydroid talks to the PulseAudio socket
      # Onboard cards default to their analog output (always "available", since internal speakers
      # have no jack detection). Prefer whichever HDMI/DP port has a display attached instead;
      # WirePlumber skips unavailable profiles and re-evaluates on hotplug. DP ports show up as
      # `hdmi-*` profiles too. Use `hdmi-surround`/`hdmi-surround71` entries for a 5.1/7.1 receiver.
      wireplumber.extraConfig."51-tv-hdmi-audio"."device.profile.priority.rules" = [{
        matches = [{ "device.api" = "alsa"; }];
        actions.update-props.priorities = [
          "output:hdmi-stereo"
          "output:hdmi-stereo-extra1"
          "output:hdmi-stereo-extra2"
          "output:hdmi-stereo-extra3"
          "output:analog-stereo"
        ];
      }];
    };

    users.users.tv = {
      isNormalUser = true;
      description = "TV kiosk";
      extraGroups = [ "video" "render" "input" "audio" ];
    };

    services.greetd = {
      enable = true;
      settings.default_session = {
        user = "tv";
        # -d: no client-side decorations, -s: allow VT switching (handy for debugging)
        command = "${pkgs.cage}/bin/cage -d -s -- ${session}";
      };
    };

    # One-time, imperative image setup (Waydroid has no declarative image config)
    systemd.services.waydroid-tv-init = {
      description = "Initialize Waydroid with Android TV images";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      before = [ "waydroid-container.service" ];
      # Key off the images rather than waydroid.cfg, since other waydroid commands write a default cfg
      unitConfig.ConditionPathExists = "!/var/lib/waydroid/images/system.img";
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        TimeoutStartSec = "30min";
        Restart = "on-failure";
        RestartSec = "30s";
      };
      script = ''
        # network-online.target doesn't guarantee DNS with scripted networking; wait for it
        for _ in $(seq 60); do
          ${pkgs.getent}/bin/getent hosts waydroid-atv.github.io >/dev/null && break
          sleep 2
        done

        ${waydroid}/bin/waydroid init -f \
          -c ${otaBase}/system \
          -v ${otaBase}/vendor \
          -r lineage \
          -s VANILLA

        # Known bug in 20260403: setup wizard gets stuck on Bluetooth remote pairing
        echo atv.setup.bt_remote_pairing=false >> /var/lib/waydroid/waydroid_base.prop

        # Restart the kiosk so it picks up the freshly initialized container
        systemctl restart --no-block greetd.service
      '';
    };
    systemd.services.waydroid-container = {
      wants = [ "waydroid-tv-init.service" ];
      after = [ "waydroid-tv-init.service" ];
    };
  };
}
