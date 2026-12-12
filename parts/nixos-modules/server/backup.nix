{
  # Backups for the datasets worth keeping (media is re-obtainable, so it's left out):
  #   - sanoid: automatic local ZFS snapshots, for undoing deletions/mistakes.
  #     Browse them at <mountpoint>/.zfs/snapshot/ (e.g. /tank/store/pgattic/.zfs/snapshot/).
  #   - restic: nightly encrypted, deduplicated offsite copy to Backblaze B2.
  #
  # One-time setup (B2: private bucket + application key restricted to that bucket):
  #   agenix -e secrets/restic-b2-env.age    # two lines:
  #                                          #   B2_ACCOUNT_ID=<keyID>
  #                                          #   B2_ACCOUNT_KEY=<applicationKey>
  #   agenix -e secrets/restic-password.age  # a long random password; ALSO save it in a password
  #                                          # manager, or the backup is unrecoverable without this server
  # Then set `bucket` below, `git add secrets/restic-*.age`, and rebuild. Until both secrets
  # exist, only sanoid is active.
  #
  # Useful commands (as root):
  #   systemctl start restic-backups-b2      # run a backup now
  #   journalctl -u restic-backups-b2 -f     # watch it
  #   restic-b2 snapshots                    # list backups (wrapper with repo + creds preset)
  #   restic-b2 restore latest --target /tmp/restore --include /tank/store/pgattic/.zfs/snapshot/restic/<path>
  flake.nixosModules.backup = { config, lib, ... }: let
    bucket = "corlessfam-backup";
    datasets = [ "tank/store" "tank/appdata" ]; # (secrets live in agenix, in the repo)
    snap = "restic"; # name of the temporary snapshot restic reads from
    zfs = "${config.boot.zfs.package}/bin/zfs";
    secretsDir = ../../../secrets;
    # restic turns on once both secrets exist (and are `git add`ed, or the flake can't see them)
    haveSecrets = builtins.pathExists (secretsDir + "/restic-b2-env.age")
      && builtins.pathExists (secretsDir + "/restic-password.age");
  in {
    services.sanoid = {
      enable = true;
      templates.default = {
        autosnap = true;
        autoprune = true;
        hourly = 24;
        daily = 30;
        monthly = 12;
        yearly = 0;
      };
      datasets = builtins.listToAttrs (map (name: {
        inherit name;
        value = { useTemplate = [ "default" ]; recursive = true; };
      }) datasets);
    };

    services.restic.backups.b2 = lib.mkIf haveSecrets {
      initialize = true;
      repository = "b2:${bucket}:corlessfam";
      environmentFile = config.age.secrets.restic-b2-env.path;
      passwordFile = config.age.secrets.restic-password.path;

      # Back up from a fresh recursive snapshot instead of the live files, so every dataset
      # (and Postgres in tank/appdata) is captured at one consistent instant. The snapshot keeps
      # the same name each run, so restic sees stable paths and only uploads what changed.
      backupPrepareCommand = ''
        for ds in ${toString datasets}; do
          ${zfs} destroy -r "$ds@${snap}" 2>/dev/null || true
          ${zfs} snapshot -r "$ds@${snap}"
        done
      '';
      backupCleanupCommand = ''
        for ds in ${toString datasets}; do
          ${zfs} destroy -r "$ds@${snap}" || true
        done
      '';
      # Every dataset (including children) has its own .zfs dir, so list each one.
      dynamicFilesFrom = ''
        ${zfs} list -H -o mountpoint -r ${toString datasets} \
          | grep '^/' | sed 's|$|/.zfs/snapshot/${snap}|'
      '';
      exclude = [
        # Immich regenerates these from the originals
        "/tank/store/immich/.zfs/snapshot/${snap}/thumbs"
        "/tank/store/immich/.zfs/snapshot/${snap}/encoded-video"
      ];

      timerConfig = {
        OnCalendar = "04:00";
        RandomizedDelaySec = "30m";
        Persistent = true; # catch up if the server was off at 4am
      };
      pruneOpts = [
        "--keep-daily 7"
        "--keep-weekly 5"
        "--keep-monthly 12"
        "--keep-yearly 3"
      ];
      checkOpts = [ "--read-data-subset=2%" ]; # spot-check a slice of the uploaded data each run
    };

    age.secrets = lib.mkIf haveSecrets {
      restic-b2-env = {
        file = secretsDir + "/restic-b2-env.age";
        owner = "root"; group = "root"; mode = "0400";
      };
      restic-password = {
        file = secretsDir + "/restic-password.age";
        owner = "root"; group = "root"; mode = "0400";
      };
    };
  };
}
