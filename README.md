# credfeto-oxidized

[Oxidized](https://github.com/ytti/oxidized) on VM `oxidized.lan` (192.168.150.32): hourly configuration
backups of the network devices, committed to git and pushed to the private repo
`dnyw4l3n13/network-config`.

## Deploy

On the VM, as root:

```sh
git clone https://github.com/credfeto/credfeto-oxidized.git /root/credfeto-oxidized
cd /root/credfeto-oxidized
cp example.env .env
./install
```

`./install` sets up the host and then runs `./update` (see [Host scripts](#host-scripts)). The first `./install` creates two SSH key pairs in `DATA_DIR/keys` and prints the public keys:

- `devices_ed25519.pub`: add it to the read-only `backup` user on each device in `oxidized/router.db`.
- `deploy_ed25519.pub`: add it to `dnyw4l3n13/network-config` as a deploy key **with write access**.

Devices are listed in `oxidized/router.db` as `name:model`, the name being the management DNS name, which
Oxidized resolves itself; there is no ip column (Oxidized ignores anything there that isn't an IP address and
resolves the name instead). Settings are in `oxidized/config`. Edit them here and commit; the next `update` that applies the commit
copies them to `DATA_DIR`, after `oxidized/check-router-db`, which refuses a `router.db` that doesn't fit the csv
source map.

## Host scripts

Every git-deployed stack has the same four scripts at the top of its checkout. Run them as root:

| Script      | Does                                                                                                                                                                                                                                                                                                                                                                                                                                                              |
|-------------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `install`   | Sets up everything that runs on the host: `DATA_DIR` owned by the container's user, the SSH keys (created once) and the local backup repo, `/usr/local/bin/oxidized-egress`, the systemd units and timers in `systemd/` (`oxidized-update.timer`, `oxidized-egress-refresh.timer`, `oxidized-firewall-sync.timer`) and the `/usr/local/sbin/oxidized-update` and `/usr/local/sbin/oxidized-firewall-sync` links. Then calls `update`. Idempotent: safe to re-run. |
| `update`    | What the hourly timer runs. Brings in committed changes: `git pull --ff-only` (under the update lock), images, `docker compose up -d`, and, when there is a commit it has not applied yet, the runtime config in `DATA_DIR` and the egress table (`firewall/configure`). It does not set up services, except that it runs `install --no-update` when the commits it applies changed the units.                                                                    |
| `uninstall` | Tears down everything `install` set up: stops and removes the stack, disables and removes the units and timers, deletes the egress table (and any firewalld egress policy an older version left), removes the links, `oxidized-egress`, its ranges and the state files. Leaves `DATA_DIR` (config, SSH keys, local backup repo) and `.env` alone unless run with `--purge`.                                                                                       |
| `reset`     | Calls `uninstall`, then `install`, so it ends in the same state as a fresh `install`.                                                                                                                                                                                                                                                                                                                                                                             |

- `install` is the way to re-apply the host set-up by hand; a manual `./update` no longer does it. Run `./install` after changing `UPDATE_MINUTE`, `OXIDIZED_FIREWALL_ENFORCE` or `DATA_DIR` in `.env`.
- A manual `./update` with no new commit no longer repairs drift: a config file in `DATA_DIR` edited by hand, for example, stays as it is. Only `./install`, or the next commit `update` applies, puts it back.
- `uninstall` deletes the egress table `inet oxd_egress`, so the host's outbound traffic is unfiltered until the next `./install`.
- `uninstall` and `reset` stop Oxidized, so no backups are taken until `./install` has run.
- `update` records the commit it applied in `/var/lib/credfeto-oxidized-host/update-applied-head` at the end of a successful run only, so a failed run is applied again by the next one. It compares `HEAD` with that record, not only with its own pull, so a commit `firewall/sync` pulled first is still applied.
- When a commit between the record and `HEAD` changes `systemd/`, `install` or `lib/units.sh` (what `install` renders into the units and timers), `update` runs `install --no-update` first, so a changed unit or timer lands without a manual run. A host with no record gets the same. A run with nothing new touches no units.
- State directories: the scripts' own root-owned state is in `/var/lib/credfeto-oxidized-host`, not `/var/lib/credfeto-oxidized`, because that is the default `DATA_DIR`, which `install` hands to the container's user and `docker-compose.yml` mounts into the container. Versions before this kept the record in `/var/lib/oxidized-update`: `install` (which the first `update` of this version runs) moves every file the new directory lacks, then removes the old one, and until then `update` reads the record from the old place too. `uninstall` removes both. The firewall's own state (`egress-enforce`, `egress-devices`, `firewall-applied-head` and `oxidized-egress`'s cache) is still in `/var/lib/credfeto-oxidized`; `uninstall` removes those files only, and the GitHub and Cloudflare ranges are in `/usr/local/share/credfeto-oxidized`.
- The first deploy needs no manual step: the running timer's `update` pulls this version, finds that the commits since its record changed `install` and `systemd/`, and runs `install --no-update`.
- Shared code is in `lib/`, one small file per concern, and each script sources only what it uses: `log.sh` (`die`, `info`, `warn`, `success`), `root.sh` (`is_root`), `env.sh` (reading `.env`), `lock.sh` (the update lock), `git.sh` (git as the checkout's owner), `state.sh` (state paths, `DATA_DIR` and moving the old state directory), `data.sh` (the image and its container user), `units.sh` (the units and the timer minute), `egress.sh` (installing `oxidized-egress`) and `firewall.sh` (retiring the old firewalld egress policies).

## Scheduled updates

`install` installs and enables `oxidized-update.timer`, which runs `update` as root through `oxidized-update.service` once an hour, at a fixed minute with no random delay. Nothing else updates the containers.

Each run:

1. Pulls the checkout (`git pull --ff-only`) and, when that brought new commits, re-runs the new `update` once.
2. When the commits since the last applied one changed the units (see [Host scripts](#host-scripts)), runs `install --no-update`.
3. Pulls the images (`docker compose pull`), runs `docker compose up -d --remove-orphans`, which recreates only the containers whose image or config changed, and prunes the replaced images. A run with nothing new recreates nothing.
4. When the checkout is at a commit `update` has not applied yet (whoever pulled it: `oxidized-firewall-sync.timer` pulls it too), also refreshes the runtime config in `DATA_DIR` (after `oxidized/check-router-db`) and runs `firewall/configure`. A run with nothing new, by hand or by the timer, skips this.
5. Records the commit it applied in `/var/lib/credfeto-oxidized-host/update-applied-head` (root-owned, outside `DATA_DIR`) as its last step, so a run that fails applies it again on the next run. A run with no usable record applies everything and runs `install --no-update` once.
6. Exits non-zero on any failure, so a failed run shows in `systemctl --failed`.

`install`, `update`, `uninstall`, the timer and `oxidized-firewall-sync` all hold `/run/oxidized-update.lock`, so no two of them pull the checkout at once: a manual run while another holds it stops with an error, a timer run waits up to 2 minutes and is then skipped, and a firewall sync that finds it held is skipped. The `update` that `install` runs and the `install --no-update` that `update` runs share the lock their caller holds. When the checkout is not owned by root, `update` and `oxidized-firewall-sync` run git as the checkout's owner, so the scheduled pulls leave no root-owned files in the checkout.

| Variable        | Required | Default                               | Description                                                             |
|-----------------|----------|---------------------------------------|-------------------------------------------------------------------------|
| `UPDATE_MINUTE` | No       | minute of `WATCHTOWER_SCHEDULE`, `00` | Minute past each hour (`0`-`59`) at which `oxidized-update.timer` runs. |

When `UPDATE_MINUTE` is unset, the minute comes from the minute field of an old `WATCHTOWER_SCHEDULE` still in `.env` (`0 52 * * * *` or `52 * * * *` gives minute `52`), so the host keeps its old Watchtower slot without an `.env` edit; with neither set, the timer runs on the hour. A value that is not a single minute (`*/5`, a list, `60`) makes `install` fail and asks for `UPDATE_MINUTE`. After changing `UPDATE_MINUTE`, run `./install` to apply it.

To update by hand and check the timer, as root:

```sh
cd /root/credfeto-oxidized
./update
systemctl list-timers oxidized-update.timer
journalctl -u oxidized-update.service --since -1d
```

## Host firewall

`update` runs `firewall/configure` when it applies a commit (and so does the `update` that `install` runs). It locks the host's egress down with one nftables table, `inet oxd_egress`, built and loaded by `firewall/egress`:

| Chain        | Traffic                     | Allowed                                                                                                                                                                                     |
|--------------|-----------------------------|---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `host_out`   | host -> anywhere            | DNS to the fleet's DNS servers, NTP to the router, HTTPS to the proxies, journald uploads to monitoring, GitHub, ghcr.io, Docker Hub, Cloudflare, chaotic-aur, pkgstats, the Arch WKD, ICMP |
| `docker_fwd` | containers -> outside world | DNS, HTTPS to the proxies, SSH to the devices in `oxidized/router.db`, GitHub over SSH (the backup push), Docker Hub and Cloudflare (left from Watchtower)                                  |

Ingress needs nothing extra: no ports are published, and SSH is left to the host's base configuration. A device added to `oxidized/router.db` is allowed by the next `update` that applies the commit; `firewall/egress` re-resolves the device names every 10 minutes (keeping the last good answer if a name doesn't resolve), so an address change needs no `./update`.

The whole table, address sets included, is replaced in a single `nft -f` transaction: a refresh never makes firewalld reload, and a ruleset that fails to load leaves the previous one in place. firewalld keeps the host's base zones and never sees this table.

Two timers keep it current:

- `oxidized-egress-refresh.timer` (30 seconds after boot, then every 10 minutes) rebuilds the table's address sets for destinations without a stable address: names resolved from DNS (a name that does not resolve keeps its last good addresses), plus GitHub's and Cloudflare's published ranges (`firewall/github-egress-ranges` and `firewall/cloudflare-egress-ranges`). It only loads the table when it differs from the loaded one.
- `oxidized-firewall-sync.timer` (every 15 minutes) pulls the checkout (as its owner, holding the update lock) and re-runs `firewall/configure` when anything under `firewall/` changed since the commit it last applied. Container, compose, device list and unit changes are applied by `oxidized-update.timer` (see [Scheduled updates](#scheduled-updates)).

The `Repo: Update egress ranges` workflow regenerates the two range files daily and commits any change to main, refusing a list that has shrunk by more than a fifth.

`OXIDIZED_FIREWALL_ENFORCE` in `.env` is the only switch. Unset or anything other than `true` is observation mode: every rule is in place, but traffic that matches none of them still flows and is logged with the prefix `oxd-egress-unmatched:` or `oxd-egress-docker-unmatched:` (rate-limited to 30 a minute). Run in observation mode first and check the journal for anything legitimate that is not covered:

```sh
sudo journalctl -k --since -1d | grep -E 'oxd-egress(-docker)?-unmatched'
```

then set `OXIDIZED_FIREWALL_ENFORCE=true` and run `./install`. To see the live egress rules:

```sh
sudo nft list table inet oxd_egress
```

## Tests

```sh
./acceptance-test
```

`./acceptance-test` runs the bats tests in `test/` (with `--jobs` when GNU parallel is installed) and exits non-zero if any fails. It needs `bats` and `python3` (for `oxidized/check-router-db`).

`test/*.bats` run the real `install`, `update`, `uninstall`, `reset`, `firewall/configure` and `firewall/sync` on a throwaway host: a local origin and checkout, every host path under a temporary root (`OXIDIZED_UPDATE_ROOT`, unset on a real host) and stubs on `PATH` for `systemctl`, `docker`, `nft`, `firewall-cmd`, `ssh-keygen` and the rest (`test/helpers/`). No root is needed. The `PR: Acceptance Tests` workflow runs `./acceptance-test` on every pull request.

## Build Status

| Branch  | Status                                                |
|---------|-------------------------------------------------------|
| main    | [![Build: Pre-Release][pre-release-img]][pre-release] |
| release | [![Build: Release][release-img]][release]             |

## Changelog

View [changelog][changelog].

## Contributing

See [contributing guidelines][contributing].

## Security

See [security policy][security].

## Licence

This project is licensed under the [MIT Licence][licence].

[changelog]: CHANGELOG.md
[contributing]: CONTRIBUTING.md
[licence]: LICENSE
[pre-release-img]: https://github.com/credfeto/cs-template/actions/workflows/build-and-publish-pre-release.yml/badge.svg
[pre-release]: https://github.com/credfeto/cs-template/actions/workflows/build-and-publish-pre-release.yml
[release-img]: https://github.com/credfeto/cs-template/actions/workflows/build-and-publish-release.yml/badge.svg
[release]: https://github.com/credfeto/cs-template/actions/workflows/build-and-publish-release.yml
[security]: SECURITY.md
