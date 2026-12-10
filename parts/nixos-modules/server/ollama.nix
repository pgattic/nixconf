let
  port = 4200;
  lanCidr = "192.168.1.0/24";
in {
  flake.nixosModules.ollama = { pkgs, ... }: {
    services.ollama = {
      enable = true;
      host = "127.0.0.1";
      loadModels = [ "qwen3.5:4b" "granite4:tiny-h" ];
      environmentVariables = {
        OLLAMA_KEEP_ALIVE = "10m";
        OLLAMA_MAX_LOADED_MODELS = "1";
        OLLAMA_NUM_PARALLEL = "1";
        OLLAMA_CONTEXT_LENGTH = "16384";
      };
    };

    systemd.services.ollama.serviceConfig = {
      MemoryMax = "10G";
      CPUWeight = 50;
      Nice = 10;
    };

    services.open-webui = {
      inherit port;
      enable = true;
      host = "0.0.0.0";
      environment.OLLAMA_BASE_URL = "http://127.0.0.1:11434";
    };

    networking.firewall.extraCommands = ''
      iptables -A nixos-fw -p tcp -s ${lanCidr} --dport ${toString port} -j nixos-fw-accept
    '';
  };
}
