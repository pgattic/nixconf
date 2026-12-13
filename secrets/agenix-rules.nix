let
  keys = {
    t480 =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIN+tQ11EwCLxsnFls30h6ht7mEOAJ+JapnD61tzu/urS pgattic@gmail.com";
    corlessfam =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOEr1PnXeVIAfhaaPQUfEE66y9T7sZ8zvdxC3jfBdBLO pgattic@gmail.com";
    corlessfam_root =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICX9GZ7BgbubQe/hOOl2eCqhud/x2lb5vzSYskuK8a4f root@nixos";
  };
  all = builtins.attrValues keys;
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
  "ntfy-env.age" = { publicKeys = all; armor = true; };
  "ntfy-alerts-token.age" = { publicKeys = all; armor = true; };
  "scripguessr-env.age" = { publicKeys = all; armor = true; };
}

