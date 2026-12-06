# Changelog

## Unreleased

- `container`: several containers can share one service account, a private network and start-up ordering, without
  pods (so it works on podman 4.9). `container_home` (default `container_base_dir/container_name`, as before) decouples
  the account's home from the container's name: calls with the same `container_user` and `container_home` share the
  account and its rootless podman. `container_network` writes the Quadlet `<name>.network` unit (podman network
  `<name>`, raw `[Network]` lines in `container_network_extra`) and joins the container to it, so containers reach each
  other by name. `container_unit_extra` and `container_service_extra` add raw `[Unit]` (e.g. `Requires=`/`After=` on
  another container's unit) and `[Service]` lines. With none of them set, the units, accounts and files are the same
  as before. The account's comment now comes from its home's name (the container's name by default), and a build
  context is `~/build-<name>` when the home isn't named after the container. With a network the role creates
  `/var/lib/cni` if missing: podman 4 (Ubuntu 24.04) otherwise mounts an empty directory over `/var/lib` for rootless
  networks, hiding the account's network configs ("network not found"). The `container` scenario also runs two
  containers of one account on a network.
- `s3_mount`: an entry's `owner` makes its files and directories show as owned by that existing account (rclone
  `--uid`) instead of `selfhosted-s3`; group and modes stay. For apps that must own their files, e.g. to set their
  modification times, which `group: selfhosted-s3` doesn't allow. An entry's `umask` (default `"002"`, as before)
  sets rclone `--umask`; `"007"` keeps other local accounts out of the files. The docs now say `cache_max_size` is a
  soft cap. The loops over the entries no longer show their secret keys with `-v`.
- New role `immich`: Immich `v3.4.2` (`immich_version`, server and machine learning; Postgres and Valkey pinned by
  digest as in the release's `docker-compose.yml`) as four containers of one account `immich_user` (default
  `selfhosted-immich`) on a private podman network, using the new `container` options; the server's unit requires
  the database's and Valkey's, and only the server publishes a port, `127.0.0.1:<immich_port>` (default 2283), with
  `IMMICH_TRUSTED_PROXIES` set to the network's subnet. Each folder's host location is a variable
  (`immich_<folder>_location`): inside the local data dir, an `s3_mount` mount under `/srv/s3` (required to be mounted,
  with `group: selfhosted-s3`), or another local directory. By default library (originals, storage template on),
  thumbs, encoded-video and backups (the database dumps) are on S3 mounts and upload and profile stay local, as do
  Postgres and the model cache. The system config is rendered to `IMMICH_CONFIG_FILE` from the role's defaults with
  `immich_config` deep-merged over them: integrity checks, external library scan and file watching off
  (`immich_checksum_check` for a monthly checksum run), storage template, nightly tasks, database dump and machine
  learning (smart search, faces, OCR) on. `immich_ml_enable` (default true) switches the machine learning container.
  The required `immich_db_password` reaches the containers in 0600 env files. The `user` entry point creates the
  account before the mounts, whose entries need `owner: selfhosted-immich` (the role checks it) and should have
  `umask: "007"`; the role adds the account to `selfhosted-s3` before any container starts; the README documents the recommended
  rclone settings, a local disk budget and the single-writer assumption. Playbook `afmigoo.selfhosted.immich` (account,
  `s3_mount`, then the role), and `afmigoo.selfhosted.verify` checks it. Molecule scenario `immich` against Garage,
  machine learning off.
- `container`: a running container keeps its copy of a FUSE mount after the mount's unit restarts or crashes
  ("Transport endpoint is not connected"). A `container_host_mounts` entry's new `unit` names the system unit that
  provides the mount (default `selfhosted-s3-<name>.service` for `/srv/s3/<name>`, an `s3_mount` mount; none for other
  paths, or with `""`); the role writes a root-owned drop-in
  `/etc/systemd/system/<unit>.d/50-<container_user>.<container_name>.conf` that stops the container (blocking) whenever
  the unit stops, also after a crash, and starts it once the unit is up, and reloads systemd without restarting the
  unit. A drop-in on a unit that no longer provides one of the container's mounts is removed. `require_mountpoint`
  stays what keeps the container off the empty directory at boot. The `verification` entry point takes
  `container_host_mounts` and checks the units loaded the drop-ins. The `container` scenario restarts a stand-in unit.
- `s3_mount`: `ExecStopPost=` unmounts too, so a crashed rclone's dead mount is cleared at once, before the containers
  that use it are stopped, instead of on the next start (a changed unit restarts the mounts once). Each stop of a
  mount now waits for the containers that use it to stop (see `container`). The `verification` entry point also lists
  each remote (`rclone lsf --max-depth 1`) as the unit's user with its env file, through `systemd-run`, and fails with
  a hint at the key and its bucket scope: a key that may not read the bucket still mounts it, and then every access
  fails with 403. The `s3_mount` scenario checks both.
- `immich`: machine learning listens on `IMMICH_HOST=0.0.0.0`; Immich's default `[::]` crash-looped it ("Address family
  not supported") on a kernel without IPv6 (`afmigoo.provision.harden`). `immich_external_mounts` adds external
  libraries as host mounts of the server (read-only by default; paths outside `/data`, `/config` and `/usr/src`;
  their groups joined before any container starts); add them as External Libraries in Immich and scan by hand.
  `immich_server_env`, `immich_ml_env`, `immich_postgres_env` and `immich_redis_env` are combined over each container's
  environment. The `verification` entry point pings machine learning from the server. The `immich` scenario now runs
  machine learning (smart search, faces and OCR off) on hosts rebooted with `ipv6.disable=1`, an external library and
  an environment override, and restarts the library mount, expecting the server to restart and read it again.
- `container`: resource limits as systemd cgroup settings. `container_resources` (`memory_low`, `memory_high`,
  `memory_max`, `cpu_weight`, `cpu_quota`, `tasks_max`, checked as in `afmigoo.provision.podman`) go into the
  container's unit as `MemoryLow=` ... `TasksMax=`, so they bind conmon and the container (Quadlet's
  `--cgroups=split`); a change restarts the container. `container_user_resources` (same keys) limits all containers of
  `container_user` together as a root-owned drop-in `/etc/systemd/system/user-<uid>.slice.d/50-selfhosted-resources.conf`,
  applied without a restart (a daemon-reload alone doesn't update an active slice's cgroup files, so the role starts a
  no-op unit in the slice); empty removes it. Calls for one user must pass the same value (the
  role fails when a call in the same run differs). Both need cgroup v2. The `verification` entry point takes both and
  compares them with what systemd applied, checks the container runs inside its unit's cgroup and that the user's
  systemd has the `memory`, `cpu` and `pids` controllers, and fails on a leftover slice drop-in. The `container`
  scenario reads the cgroup files, has an allocation above `memory_max` OOM-killed, and checks the conflict check and
  the removal.
- `immich`, `caddy`, `minecraft`: `immich_server_resources`, `immich_ml_resources`, `immich_postgres_resources`,
  `immich_redis_resources` and `immich_user_resources`; `caddy_resources` and `caddy_user_resources`;
  `minecraft_resources` and `minecraft_user_resources` (`memory_high`/`memory_max` must be above `minecraft_memory`),
  passed to `container` and to its verification.
- `s3_mount`: the mounts' units run in `selfhosted.slice` (`Slice=`), next to `system.slice` and `user.slice`;
  existing units move there on the next run, which restarts them once (together with the `ExecStopPost=` change).
  `s3_mount_slice_resources` (same keys) limits all mounts together as the drop-in
  `/etc/systemd/system/selfhosted.slice.d/50-s3-mount-resources.conf`. The `verification` entry point checks the slice
  of each unit and the slice's properties. The README's new "Resource limits" section covers the three levels and
  suggested values.

## 0.2.0

- `caddy`: DNS-01 challenges, for names the CA can't reach (e.g. records pointing into a VPN). `caddy_acme_dns`
  (`module`, `provider`) builds `caddy_image` with that caddy-dns module on the host (`xcaddy` in
  `caddy_builder_image`, default `<caddy_image>-builder`) and renders `acme_dns <provider>`. `caddy_secret_env` passes
  secrets such as the API token to the container and to `caddy validate` through 0600 env files, for `{env.NAME}`
  placeholders in the provider line. `caddy_acme_dns_resolvers` sets the resolvers Caddy checks the TXT record with,
  for split-horizon DNS. A rebuilt image or changed secrets restart Caddy. The `caddy` scenario builds the image with
  the Cloudflare module and now needs 2 GiB per VM.
- Playbook `afmigoo.selfhosted.minecraft_full` renamed to `afmigoo.selfhosted.minecraft_from_scratch` (breaking).
  The `<app>_full` naming convention for the "fresh host to working app" playbooks is renamed `<app>_from_scratch`
  for this and future apps: "full" suggested everything enabled, while the playbooks only do the minimum to get
  from a bare host to the app (`afmigoo.provision.base`, `harden` and `podman`, then `<app>`). The Molecule scenario
  `playbook-minecraft_full` is renamed `playbook-minecraft_from_scratch` to match.
- Depends on `afmigoo.provision` v0.5.0 (was v0.4.1). Its `podman` role no longer installs `acl`, so `container`
  installs it itself: Ansible needs `setfacl` to run tasks as the service user when it logs in as a user other than
  root.
- New role `systemd_service`: a library role that runs one host service as a systemd system unit
  `/etc/systemd/system/<systemd_service_name>.service` under its own system account `systemd_service_user` (default
  `selfhosted-<name>`, with a group of the same name, home `systemd_service_home`, default
  `/var/lib/selfhosted/<name>`), with the same foreign-account guard as `container`. The caller passes raw `[Unit]`
  and `[Service]` lines; the role adds `User=`, `Group=`, `Restart=on-failure` and `[Install]`
  `WantedBy=multi-user.target`, writes secret env to a root-only 0600 EnvironmentFile in `/etc/selfhosted` (removed
  when empty), enables and starts the unit and restarts it when the unit or its secrets change.
  `systemd_service_state: absent` stops, disables and removes the unit and its env file. Molecule scenario
  `systemd_service`, which also runs converge in check mode on the fresh hosts first.
- `container`: `container_host_mounts`, for host directories that are mountpoints of their own (e.g. a FUSE mount).
  Each entry (`host`, `path`, `read_only` default true, `group`, `require_mountpoint` default true) becomes
  `Volume=<host>:<path>:rslave[,ro]`, without the ownership requirement of `container_volumes`. `group` adds the
  service user to that host group (restarting its user systemd when that changes) and the container keeps it with
  `--group-add keep-groups`. `require_mountpoint` fails the run while the host path isn't mounted and adds
  `ExecStartPre=/usr/bin/mountpoint -q <host>` with `RestartSec=10` and no start limit, so the container never
  starts on the empty directory underneath. The `container` scenario covers all of this with a tmpfs.
- New role `s3_mount`: mounts each entry of `s3_mount_buckets` (`name`, `bucket`, `endpoint`, `access_key_id`,
  `secret_access_key`, `cache_max_size`, and optional `prefix`, `provider` (default `Other`, `Cloudflare` for R2),
  `region` (default `us-east-1`), `read_only`, `rclone_args` and `state`) at `/srv/s3/<name>` with the distro's `rclone
  mount` (`Type=notify`, full VFS cache in `/var/cache/selfhosted-s3/<name>`, `--allow-other`, `--default-permissions`,
  `--umask 002`), as the unit `selfhosted-s3-<name>.service` run with `systemd_service` by the shared account and group
  `selfhosted-s3`. `rclone_args` is a dict of further `rclone mount` options combined over the role's defaults
  (`vfs_cache_max_age: 24h`, `dir_cache_time: 1m`): `dir_cache_time: 5m` renders as `--dir-cache-time=5m`, `true` as a
  bare flag, `false` or null drops the option. Credentials are `RCLONE_CONFIG_S3_*` variables in the unit's root-only
  env file, with `no_check_bucket`. The directory under each mount is `selfhosted-s3`'s with mode 0700, so nothing is
  written locally while it's unmounted. `state: absent` removes the unit, env file and cache and keeps the mountpoint.
  Installs `rclone` and `fuse3`, sets `user_allow_other`, and where AppArmor confines `fusermount3` (Ubuntu 26.04)
  allows `/srv/s3/*` in `/etc/apparmor.d/local/fusermount3`. `systemd_service` gets a `user` entry point for it.
  Playbook `afmigoo.selfhosted.s3_mount`, and `afmigoo.selfhosted.verify` checks it. Molecule scenario `s3_mount`
  against a Garage server in podman.
- New role `caddy`: Caddy (`docker.io/library/caddy:2.11.9`) as the host's reverse proxy and TLS terminator, run with
  `container` as `caddy_user` (default `selfhosted-caddy`) with `Network=host`: HTTP on 80, HTTPS on `caddy_https_port`
  (default 443, written into each site address without a port, so HTTP->HTTPS redirects keep it). The Caddyfile comes
  from `caddy_acme_email` (required), `caddy_sites` (`address`, `upstream` on 127.0.0.1, raw `extra` directives) and
  `caddy_global_extra`, is checked with `caddy validate` before it's installed and applied with `caddy reload`; the
  admin API is a unix socket only the service account reaches. Data and config persist in
  `/var/lib/selfhosted/<caddy_name>`. The role checks, and never sets, that
  `net.ipv4.ip_unprivileged_port_start` is at or below the lowest port Caddy binds and that an active ufw allows its
  ports, pointing at `harden_os_sysctl_overwrite` and `harden_ufw_allowed_ports` of `afmigoo.provision.harden`.
  Playbook `afmigoo.selfhosted.caddy`, and `afmigoo.selfhosted.verify` checks it. Molecule scenario `caddy` with
  Caddy's internal CA, which also checks the reload, validation and both host checks.

## 0.1.0

- New role `container`: a library role that runs one container as a rootless podman Quadlet unit under its own
  system account `container_user` (default `selfhosted-<container_name>`, home `container_base_dir/<container_name>`,
  default base dir `/var/lib/selfhosted`), namespaced so it can't collide with a distro account or another service's
  user (e.g. a plain `postgres`). The account gets a non-overlapping subuid/subgid range and lingering. Before
  touching it, the role looks the account up and fails instead of modifying it if it already exists with a
  different home. It pulls `container_image` or builds `container_build` on the host as that user, writes plain env
  into the unit and secret env into a 0600 EnvironmentFile, and restarts the service when the unit, image or secrets
  change. It asserts podman >= 4.4 and installs nothing. The container, image and unit names still come from
  `container_name` alone.
- New role `minecraft`: a Paper or Fabric server (`minecraft_backend`) whose image is built on the host (mcrcon from
  source, Eclipse Temurin 25 JRE). `minecraft_backend_spec` overrides single keys of the backend's pinned defaults:
  Paper 26.3 build 244, its jar checked against its sha256; Fabric 26.3 with loader 0.20.1, its installer 1.1.2
  checked against its sha256 and run while the image builds, and `mods`, a list of `{url, sha256}` downloaded to
  `data/mods` (checked when a sha256 is given, never deleted). Each backend also takes `template`, its Containerfile
  template, and `template_args`, extra variables for it. It requires `minecraft_eula: true`, manages `eula.txt`
  and the `server.properties` keys in `minecraft_properties`, and can enable RCON inside the container. Its data lives
  in `/var/lib/selfhosted/<minecraft_name>/data`, owned by `minecraft_user` (default `selfhosted-<minecraft_name>`),
  which it passes to `container` as `container_user`.
- Molecule scenarios `container` and `minecraft` (Paper) on Debian 13, Ubuntu 24.04 and 26.04, `minecraft-fabric`
  (Fabric with two mods) on Debian 13, and `playbook-minecraft_full`, which runs that playbook on bare hosts of all
  three. `container` also checks that the role refuses to touch a foreign account whose name collides with a default
  `container_user`.
- Playbooks `afmigoo.selfhosted.minecraft` (the role only), `afmigoo.selfhosted.minecraft_full` (base setup and
  hardening from `afmigoo.provision.base` and `harden`, hardening on by default with the Minecraft port open in ufw and
  `-e harden_enable=false` to skip it, podman from `afmigoo.provision.podman`, then the role) and
  `afmigoo.selfhosted.verify`.
- Depends on `afmigoo.provision` (git, tag v0.4.1) for the `*_full` playbooks.
- CI on GitHub Actions, as in afmigoo.provision: ansible-lint, building and installing the collection and
  syntax-checking its playbooks, gitleaks, actionlint, zizmor and a changelog check. Dependabot for pip and actions, one
  grouped PR per ecosystem.
