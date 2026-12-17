{ ... }: let
  port = 51820; # UDP, forwarded to this server by the router
  iface = "wg-home"; # (qbittorrent's Mullvad tunnel is "wg0", in its own namespace)
  subnet = "10.100.0"; # server is .1
  lanInterface = "enp0s31f6";
  peerDir = ./wireguard-peers;
  # Devices allowed in, and the last part of their VPN address. Add one with
  # `~/wireguard-add-peer.sh <name> <number>` (number as listed here), then rebuild.
  peerNumbers = {
    phone = 2;
    mbair = 3;
  };
in {
  # Home VPN: away from home, devices tunnel ALL their traffic through this server and out of the
  # home network ("full tunnel"). Requests to our own sites then loop back through the router
  # exactly like at home (arriving from 192.168.1.1), so the LAN-only sites (copyparty, yubal,
  # Vaultwarden's admin page) work without changing their allow lists. Services reached at this
  # server's own IP (qBittorrent's web UI, 192.168.1.2:6969) don't loop through the router: they see
  # the device's VPN address (10.100.0.x), so they must allow that subnet too.
  #
  # Clients: Endpoint corlessfamily.net:51820, DNS = the router, AllowedIPs 0.0.0.0/0 and ::/0.
  # The tunnel has no IPv6, so routing ::/0 into it just stops IPv6 from leaking around it (apps
  # fall back to IPv4; our sites are IPv4-only anyway).
  #
  # Each device has its own key pair (only the public half is kept, in wireguard-peers/) and a
  # pre-shared key (secrets/wireguard-psk-<name>.age), which also keeps recorded traffic safe
  # from future quantum computers. A device appears here once both of its files exist.
  flake.nixosModules.wireguard = { config, lib, ... }: let
    readKey = file: lib.removeSuffix "\n" (builtins.readFile file);
    secretFile = name: ../../../secrets/wireguard-psk-${name}.age;
    peers = lib.filterAttrs
      (name: _: builtins.pathExists (peerDir + "/${name}.pub") && builtins.pathExists (secretFile name))
      peerNumbers;
  in {
    networking.wireguard.interfaces.${iface} = {
      ips = [ "${subnet}.1/24" ];
      listenPort = port;
      privateKeyFile = config.age.secrets.wireguard-server-key.path;
      peers = lib.mapAttrsToList (name: number: {
        inherit name;
        publicKey = readKey (peerDir + "/${name}.pub");
        presharedKeyFile = config.age.secrets."wireguard-psk-${name}".path;
        allowedIPs = [ "${subnet}.${toString number}/32" ];
      }) peers;
    };

    # Send VPN clients' traffic out through the LAN (masqueraded as this server)
    networking.nat = {
      enable = true;
      externalInterface = lanInterface;
      internalInterfaces = [ iface ];
    };
    networking.firewall.allowedUDPPorts = [ port ];
    networking.networkmanager.unmanaged = [ iface ];

    age.secrets = {
      wireguard-server-key = {
        file = ../../../secrets/wireguard-server-key.age;
        owner = "root"; group = "root"; mode = "0400";
      };
    } // lib.mapAttrs' (name: _: lib.nameValuePair "wireguard-psk-${name}" {
      file = secretFile name;
      owner = "root"; group = "root"; mode = "0400";
    }) peers;
  };
}
