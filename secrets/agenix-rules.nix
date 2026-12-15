let
  # Quantum-safe age keys (age1pq1..., from `age-keygen` in age >= 1.4); the public halves are
  # in keys/. SSH keys can't be used: age is dropping encryption to them, see
  # https://age-encryption.org/pq-warning. Private halves:
  #   corlessfam         /var/lib/agenix/host.txt (root only), decrypts at every rebuild
  #   pgattic-corlessfam ~/.config/age/keys.txt on corlessfam, for editing on the server
  #   mbair              ~/.config/age/keys.txt on mbair (also on the offline recovery sheet)
  # Edit with `agenix -e <file> -i ~/.config/age/keys.txt`. After changing this list, run
  # `agenix -r -i ~/.config/age/keys.txt` to re-encrypt every secret to it.
  readKey = name: builtins.replaceStrings [ "\n" ] [ "" ] (builtins.readFile ./keys/${name}.pub);
  all = map readKey [ "corlessfam" "pgattic-corlessfam" "mbair" ];
in {
  "qbittorrent-pass.age" = { publicKeys = all; armor = true; };
  "namecheap-dns-env.age" = { publicKeys = all; armor = true; };
  "copyparty-pgattic.age" = { publicKeys = all; armor = true; };
  "copyparty-rgattic.age" = { publicKeys = all; armor = true; };
  "copyparty-skylar.age" = { publicKeys = all; armor = true; };
  "copyparty-jstucor.age" = { publicKeys = all; armor = true; };
  "restic-b2-env.age" = { publicKeys = all; armor = true; };
  "restic-password.age" = { publicKeys = all; armor = true; };
  "kanidm-persons.age" = { publicKeys = all; armor = true; };
  "kanidm-oauth-forgejo.age" = { publicKeys = all; armor = true; };
  "kanidm-idm-admin.age" = { publicKeys = all; armor = true; };
  "kanidm-oauth-immich.age" = { publicKeys = all; armor = true; };
  "kanidm-oauth-audiobookshelf.age" = { publicKeys = all; armor = true; };
  "kanidm-oauth-filebrowser.age" = { publicKeys = all; armor = true; };
  "mullvad-wg.age" = { publicKeys = all; armor = true; };
  "barp-hash-pgattic.age" = { publicKeys = all; armor = true; };
  "barp-hash-guest.age" = { publicKeys = all; armor = true; };
  "kanidm-oauth-barp.age" = { publicKeys = all; armor = true; };
  "kanidm-oauth-jellyfin.age" = { publicKeys = all; armor = true; };
  "vaultwarden-env.age" = { publicKeys = all; armor = true; };
  "wireguard-server-key.age" = { publicKeys = all; armor = true; };
  "wireguard-psk-phone.age" = { publicKeys = all; armor = true; };
  "wireguard-psk-mbair.age" = { publicKeys = all; armor = true; };
  "ntfy-env.age" = { publicKeys = all; armor = true; };
  "ntfy-alerts-token.age" = { publicKeys = all; armor = true; };
  "scripguessr-env.age" = { publicKeys = all; armor = true; };
}

