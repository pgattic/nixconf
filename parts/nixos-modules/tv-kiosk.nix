# Turns a (headless) host into an Android TV box: Waydroid running WayDroid-ATV images
# (https://github.com/WayDroid-ATV/waydroid-androidtv-builds), shown full-screen in a minimal
# niri session on an auto-logged-in `tv` user.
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
#
# Keys (handled by niri, so Android never sees them):
#   Ctrl+Alt+M          toggle WheelWizard (Mario Kart Wii) on top of Android
#   Volume/mute keys    system volume, with a swayosd overlay (leave Android's own volume at max)
#   Ctrl+Alt+Backspace  restart the TV session
{ inputs, self, ... }: {
  flake.nixosModules.tv-kiosk = { config, lib, pkgs, ... }: let
    wlib = inputs.nix-wrapper-modules.lib;
    waydroid = config.virtualisation.waydroid.package;
    otaBase = "https://waydroid-atv.github.io/ota/a16-tv";
    wheelwizard = self.packages.${pkgs.stdenv.hostPlatform.system}.wheelwizard-fhs;
    systemctl = "${config.systemd.package}/bin/systemctl";
    osd = "${pkgs.swayosd}/bin/swayosd-client";

    # `show-full-ui` only blocks when it is the one starting the session, so make sure no stale
    # session exists first. Loop so Android comes back if it ever exits.
    android = pkgs.writeShellScript "tv-android" ''
      while true; do
        ${waydroid}/bin/waydroid session stop >/dev/null 2>&1 || true
        ${waydroid}/bin/waydroid show-full-ui
        sleep 5
      done
    '';

    niri = wlib.evalPackage {
      inherit pkgs;
      imports = [ wlib.wrapperModules.niri ];
      settings = {
        xwayland-satellite.path = lib.getExe pkgs.xwayland-satellite;
        hotkey-overlay.skip-at-startup = true;
        prefer-no-csd = true;
        cursor = {
          hide-when-typing = true;
          hide-after-inactive-ms = 3000;
        };
        layout = {
          gaps = 0;
          focus-ring.off = {};
          border.off = {};
          background-color = "#000000";
        };
        # Everything fullscreen and focused: new windows (WheelWizard, the game) cover Android, and
        # closing them focuses Android's column again. niri won't always focus new windows by
        # itself (Waydroid keeps focus), so force it.
        window-rules = [{
          open-fullscreen = true;
          open-focused = true;
        }];

        spawn-at-startup = [
          # Let user services (tv-wheelwizard) open windows in this session
          [ systemctl "--user" "import-environment" "WAYLAND_DISPLAY" "DISPLAY" ]
          # The bundled (rounded) stylesheet isn't on XDG_CONFIG_DIRS without a system install, and
          # there's no desktop settings daemon to request dark mode, so force it
          [
            "${pkgs.coreutils}/bin/env" "GTK_THEME=Adwaita:dark"
            "${pkgs.swayosd}/bin/swayosd-server" "--style" "${pkgs.swayosd}/etc/xdg/swayosd/style.css"
          ]
          [ "${android}" ]
        ];

        binds = {
          "Ctrl+Alt+M".spawn-sh =
            "${systemctl} --user is-active -q tv-wheelwizard && ${systemctl} --user stop tv-wheelwizard || ${systemctl} --user start tv-wheelwizard";
          "Ctrl+Alt+BackSpace".quit = _: { props.skip-confirmation = true; }; # greetd starts a fresh session
          "XF86AudioRaiseVolume" = _: { props.allow-when-locked = true; content.spawn = [ osd "--output-volume" "raise" "--max-volume" "100" ]; };
          "XF86AudioLowerVolume" = _: { props.allow-when-locked = true; content.spawn = [ osd "--output-volume" "lower" ]; };
          "XF86AudioMute" = _: { props.allow-when-locked = true; content.spawn = [ osd "--output-volume" "mute-toggle" ]; };
        };
      };
    };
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
      pulse.enable = true; # Waydroid and swayosd talk to the PulseAudio socket
      # Sony controllers (DS4/DualSense) expose a headphone-jack sound card that outranks HDMI and
      # steals the default output when plugged in; the controller itself is unaffected.
      wireplumber.extraConfig."51-tv-no-controller-audio"."monitor.alsa.rules" = [{
        matches = [{ "device.vendor.id" = "0x054c"; }];
        actions.update-props."device.disabled" = true;
      }];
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

    # Mario Kart Wii, toggled with Ctrl+Alt+M
    systemd.user.services.tv-wheelwizard = {
      description = "WheelWizard on the TV";
      unitConfig.ConditionUser = "tv";
      serviceConfig = let
        # Waydroid's container service lets any user (un)freeze over the system bus. Freezing
        # Android while the game runs stops it from also reacting to the gamepad (it gets evdev
        # devices directly via persist.waydroid.uevent) and frees CPU. "-": ignore if not running.
        container = action: "-${config.systemd.package}/bin/busctl call id.waydro.Container /ContainerManager id.waydro.ContainerManager ${action}";
      in {
        # .NET's GetFolderPath(ApplicationData) returns "" when ~/.config doesn't exist yet, which
        # makes WheelWizard fall back to its (read-only) install directory and crash
        ExecStartPre = [ "${pkgs.coreutils}/bin/mkdir -p %h/.config" (container "Freeze") ];
        ExecStart = "${wheelwizard}/bin/wheelwizard-fhs";
        ExecStopPost = container "Unfreeze"; # also runs when WheelWizard exits on its own
      };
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
        command = lib.getExe niri;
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

        # Extra Android props go in waydroid.cfg's [properties] (the last section after init), which
        # `waydroid upgrade` uses to regenerate waydroid_base.prop
        cat >> /var/lib/waydroid/waydroid.cfg <<EOF
        # Known bug in 20260403: setup wizard gets stuck on Bluetooth remote pairing
        atv.setup.bt_remote_pairing = false
        # Let Android create hotplugged devices itself; needed for gamepads (replug after session start)
        persist.waydroid.uevent = true
        EOF
        ${waydroid}/bin/waydroid upgrade --offline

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
