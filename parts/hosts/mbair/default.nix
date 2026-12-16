{ inputs, withSystem, ... }: {
  flake.nixosConfigurations.mbair = withSystem "aarch64-linux" ({ self', system, ... }: inputs.nixpkgs.lib.nixosSystem {
    modules = [
      ./_hardware.nix
      inputs.nixos-apple-silicon.nixosModules.apple-silicon-support
      inputs.asahix.nixosModules.default
      inputs.home-manager.nixosModules.home-manager
      inputs.self.nixosModules.new-default

      ({ lib, pkgs, ... }: {
        networking.hostName = "mbair";
        system.stateVersion = "25.11";
        # Use `--impure` while building
        hardware.asahi = {
          enable = true;
          peripheralFirmwareDirectory = /etc/nixos/firmware;
        };
        boot.loader.efi.canTouchEfiVariables = false;
        boot.kernelPackages = lib.mkForce pkgs.linuxPackages_asahi-fairydust;

        # Uncomment this to support WPA3 (at the cost of some other connections working)
        # networking.networkmanager.wifi.backend = "iwd";
        # networking.wireless.iwd = {
        #   enable = true;
        #   settings.General.EnableNetworkConfiguration = true;
        # };

        home-manager = {
          useGlobalPkgs = true;
          useUserPackages = true;
          extraSpecialArgs = { inherit inputs; };
          users.pgattic.imports = [
            inputs.self.homeModules.base
            inputs.self.homeModules.desktop
            inputs.self.homeModules.stylix
          ];
        };

        users.users.pgattic.packages = [
          self'.packages.luanti-client
          self'.packages.nestopia-ue
          self'.packages.wheelwizard-fhs
          # self'.packages.horizon-launcher
          inputs.wasmcarts.packages.${system}.engine-linux
          inputs.nixpkgs-kopuz.legacyPackages.${system}.kopuz
          # inputs.autolith.packages.${system}.default
          pkgs.signal-desktop
          pkgs.element-desktop
          pkgs.vesktop
          pkgs.whatsapp-electron
          (pkgs.prismlauncher.override {
            jdks = [ pkgs.jdk21 pkgs.jdk25 ];
          })
          pkgs.imv
        ];

        nixconf = {
          desktop.activate-linux.enable = true;
          terminal.apps = [
            pkgs.nix-tree
            pkgs.gh
            pkgs.codex
            pkgs.claude-code
            pkgs.cursor-cli
          ];
        };

        # Autolith binary caches (from its flake's nixConfig)
        # nix.settings = {
        #   substituters = [
        #     "https://symbolics.cachix.org"
        #     "https://ci.chakany.systems/projects/autolith/nix-cache"
        #   ];
        #   trusted-public-keys = [
        #     "symbolics.cachix.org-1:Wdgpxequ4fzP4FAckIf4MqMG9OpNxWz6CttNwiGf4AI="
        #     "ci.chakany.systems-1:ddcAi38+Jg66LGr9n74yz4Qb5iBTRdBxMWk6exKKJyc="
        #   ];
        # };

        # Omarchy Mobile dev stuff
        virtualisation.docker.enable = true;
        users.users.pgattic.extraGroups = [ "docker" ];
        networking.nftables.enable = false; # Docker manages its own iptables rules; nftables reloads can wipe them
        services.envfs.enable = true;
        networking.networkmanager.ensureProfiles.profiles.omamobile-phone = {
          connection = {
            id = "omamobile-phone";
            type = "ethernet";
            autoconnect-priority = "-100";
          };
          match.driver = "cdc_ncm";
          ipv4 = {
            method = "manual";
            address1 = "172.16.42.2/24";
            never-default = "true";
          };
          ipv6.method = "disabled";
        };
      })
    ];
  });
}
