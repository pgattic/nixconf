{
  flake.nixosModules.new-default = { config, lib, pkgs, ... }: let
    cfg = config.nixconf.desktop.theming;
  in {
    options.nixconf.desktop.theming = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = config.nixconf.desktop.enable;
        description = "Whether to enable global theming";
      };
    };
    config = lib.mkIf cfg.enable {
      environment.systemPackages = [
        pkgs.adw-gtk3
        pkgs.papirus-icon-theme
        pkgs.bibata-cursors
      ];

      programs.dconf.enable = true;
      programs.dconf.profiles.user.databases = [{
        settings."org/gnome/desktop/interface" = {
          color-scheme = "prefer-dark";
          gtk-theme = "adw-gtk3-dark";
          icon-theme = "Papirus-Dark";
          cursor-theme = "Bibata-Modern-Classic";
          cursor-size = lib.gvariant.mkInt32 24;
        };
      }];

      qt = {
        enable = true;
        platformTheme = "gnome";
        style = "adwaita-dark";
      };

      environment.sessionVariables.XCURSOR_THEME = "Bibata-Modern-Classic";
    };
  };
}
