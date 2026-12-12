{
  flake.nixosModules.new-default = { config, lib, pkgs, ... }: let
    cfg = config.nixconf.remote-builder;
  in {
    options.nixconf.remote-builder = {
      enable = lib.mkEnableOption "usage of the corlessfam remote builder";
    };

    config = lib.mkIf cfg.enable {
      # Usage:
      # 1. Generate an SSH key on the client machine with this command:
      #    `sudo ssh-keygen -t ed25519 -f /root/.ssh/nixbuilder_ed25519 -C "nixbuilder-$(hostname)"`
      # 2. Copy the new public key to `keys.builder` in `globals.nix` and rebuild corlessfam:
      #    `sudo cat /root/.ssh/nixbuilder_ed25519.pub | wl-copy`
      # 3. Include this module on the client's NixOS config and rebuild the client
      # 4. SSH into corlessfam's remote builder user once to add it to the client's trusted hosts list:
      #    `sudo ssh -i /root/.ssh/nixbuilder_ed25519 nixbuilder@corlessfamily.net`
      #    (Builder keys only run the Nix daemon, so after accepting the host key this just sits
      #    there with no prompt; press Ctrl-C.)
      nix = {
        distributedBuilds = true;
        buildMachines = [
          {
            hostName = "corlessfamily.net";
            protocol = "ssh-ng";
            sshUser = "nixbuilder";
            sshKey = "/root/.ssh/nixbuilder_ed25519";
            systems = [
              "x86_64-linux"
              "aarch64-linux"
            ];
            maxJobs = 4;
            speedFactor = 2;
            supportedFeatures = [ "big-parallel" ];
          }
        ];

        settings = {
          builders-use-substitutes = true;
          max-jobs = lib.mkDefault 1;
        };
      };
    };
  };
}
