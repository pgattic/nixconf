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

    # The loader starts as soon as ollama.service is "started", before the server is listening,
    # so on a rebuild that restarts ollama it fails once (and nh treats that as a failed switch).
    systemd.services.ollama-model-loader.preStart = ''
      for _ in $(seq 60); do
        ${pkgs.curl}/bin/curl -sf http://127.0.0.1:11434/ >/dev/null && exit 0
        sleep 1
      done
      echo "ollama server not reachable after 60s" >&2
      exit 1
    '';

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
