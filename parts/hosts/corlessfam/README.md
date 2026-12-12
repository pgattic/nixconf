
# Family Home Server Setup

This module defines the Corless Family home server setup.

## Setup

There may be a couple of things you'd want to set up before building/applying this module in one shot. Here's a list of things I can think of, in no particular order:

- Nix doesn't declare ZFS partitions! But this config assumes it's been done. Set up external storage, ZFS pools, and mount point. Following are the entries found in `zfs list` at the time of writing:
```
tank
tank/appdata
tank/appdata/postgresql
tank/media
tank/media/audiobooks
tank/media/default
tank/media/home
tank/media/movies
tank/media/music
tank/media/roms
tank/store
tank/store/cookbook
tank/store/nextcloud
tank/store/pgattic
```

- For agenix, make sure to have the proper SSH key setup and files in place. See `/modules/features/agenix.nix` for their details.

- Before enabling Nextcloud for the first time, create its initial `pgattic` admin password with agenix: add `"nextcloud-admin-pass.age"` to `secrets/agenix-rules.nix`, then `agenix -e nextcloud-admin-pass.age` in `secrets/`. It is consumed through a systemd credential and is not copied into the Nix store.
