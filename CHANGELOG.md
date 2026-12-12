# Changelog

## 1.0.0-rc.2

- `app`: removed `app_bind`. A port entry without an address of its own is published on `127.0.0.1`; one that should
  be reachable names its address (`"0.0.0.0:8080:80/tcp"`, or `"{{ lan_ip }}:8080:80/tcp"` from the inventory).

## 1.0.0-rc.1

The collection is now building blocks only: app-specific logic moves to the playbooks that use it. Breaking.

- Removed the app roles `caddy`, `dufs`, `immich`, `minecraft`, `s3_mount` and `wireguard`, every playbook
  (`<app>`, `<app>_from_scratch`, `systemd_slice`, `verify`) and their Molecule scenarios. They stay in git history
  (tag `v0.4.0`). The `afmigoo.provision` dependency, which only the `*_from_scratch` playbooks used, is gone.
- `container` is replaced by `app`: one call sets up one app, an account with its containers, instead of one call per
  container. `app_name` names the account (`selfhosted-<name>`, home `/var/lib/selfhosted/<name>`); `app_containers`
  lists the containers, each entry taking the old per-container options without the `container_` prefix (`image`,
  `build`, `ports`, `volumes`, `host_mounts`, `env`, `secret_env`, `resources`, `extra`, `unit_extra`,
  `service_extra`) plus `requires` (`Requires=` and `After=` on other containers of the app). Container and unit names
  are used as given. `app_network: true` gives the app a private network named after it, `app_systemd_slice` a slice.
  - `app_directories` and `app_files` (from `content` or a `template` looked up next to the calling playbook, or
    given as an absolute path) are owned by the account and written before the containers start. Missing parents are
    the account's inside its home and root's (0755) elsewhere, so other accounts still get through them. A changed
    file restarts the containers its `restart` names, by default all of them; the restarts go to systemd as one job,
    ordered by `requires`. `app_changed_files` lists the files a call changed, for the caller to act on (a reload,
    say); the paths are logged, the contents never are.
  - Containers of the account that are no longer listed are stopped, their failed state reset, and their units, env
    files and host mount drop-ins removed; a network unit is removed when `app_network` is off. `app_state: absent`
    takes the whole app down and keeps the account and its data.
  - Published ports without an address of their own listen on `app_bind`, `127.0.0.1` by default (was
    `container_bind`, `0.0.0.0`).
  - A volume's relative host path is under the account's home, so podman named volumes aren't available.
  - A host mount under `/srv/s3/<name>` no longer defaults its `unit` to `selfhosted-s3-<name>.service`.
  - Build contexts move from `~/build` (or `~/build-<name>`) to `~/build/<name>`.
  - Removed `container_restart` (a changed `app_files` entry restarts instead; `app_restart` restarts every container)
    and the check that calls sharing an account agree on the slice, since one call now covers the account.
  - Molecule scenarios `app-defaults` and `app-full`, which also checks that a dropped container is removed and a
    file from the scenario's `templates/` dir is served.
- `systemd_service`: `systemd_service_directories` and `systemd_service_files`, as in `app` (a changed file restarts
  the service unless `restart: false`; `systemd_service_changed_files` lists the changed ones).
- `app`, `systemd_service` and `systemd_slice` have no `<role>_enable` gate any more: calling the role runs it.
  Remove `systemd_service_enable` and `systemd_slice_enable` from your vars.
- CI reads every role's argument specs from the built collection instead of syntax-checking its playbooks.
- README: an app's logs are read as root (`journalctl _UID=<uid> CONTAINER_NAME=<name>`); the account can't read the
  journal, so the old `journalctl --user` line never worked. A new Logs section says where the logs go and which limits
  apply, including the copy in `/var/log/syslog` that logrotate doesn't cap by size.
- Upgrading a host the 0.4.0 app roles set up: playbooks that recreate an app with `app` keep its account, home and
  data. Containers whose names change (Immich's `immich-server` becoming `server`, say) are replaced, the old units
  pruned, and the account's comment changes; nothing else needs doing by hand. Ports are published on `127.0.0.1`
  unless an entry names an address, so a playbook for a public port (Minecraft's 25565) must say `0.0.0.0:`.

## 0.4.0

- New role `systemd_slice`: systemd slices with resource limits, from `systemd_slice_slices`. An entry with `name`
  gets a unit file `/etc/systemd/system/<systemd_slice_prefix><name>.slice` (prefix `selfhosted-` by default, so every
  slice of the role's own is a child of `selfhosted.slice`; a dash in the name makes a child slice); an entry with
  `unit` (`system.slice`, `user.slice`, `selfhosted.slice`, ...) gets a drop-in
  `/etc/systemd/system/<unit>.d/50-selfhosted-resources.conf`, and the slice's own unit stays untouched. `resources`
  are raw resource-control directives (`{MemoryMax: 6G, CPUWeight: 400}`), as in `container_resources`, `extra` raw
  `[Slice]` lines. One daemon-reload for the whole list; since that doesn't rewrite a running slice's cgroup files,
  the role then starts a throwaway unit in each running slice whose limits changed, so they take effect without
  restarting anything. The role replaces or removes a file at one of its paths only when it carries its marker line,
  so an admin's own unit file there makes it fail. `state: absent` removes a `name`'s unit and fails while systemd
  has a unit loaded in the slice (`SliceOf=`: running ones, ones with `Slice=` on them, child slices) or a child
  slice's unit file remains in `/etc/systemd/system`, unless the same run removes that child too; for a `unit` it
  removes only the drop-in. The `verification` entry point checks only that systemd loaded the files. Playbook
  `afmigoo.selfhosted.systemd_slice`, checked by `afmigoo.selfhosted.verify`; Molecule scenarios
  `systemd_slice-defaults`, `systemd_slice-full` and `playbook-systemd_slice`; `systemd_slice-full` checks the limits
  systemd reports and that a running slice's cgroup files got the new limits.
- `container`: `container_systemd_slice`, a `systemd_slice` slice by its name without the prefix
  (`container_systemd_slice_prefix`, by default `systemd_slice_prefix`, else `selfhosted-`). A root-owned drop-in
  `/etc/systemd/system/user@<uid>.service.d/50-selfhosted-slice.conf` puts the service user's whole systemd in the
  slice, so every container of the account runs in it; calls that share a user and disagree in one run fail, and a
  later run that moves the user warns. Whenever the user's systemd doesn't run in the wanted slice the role restarts
  it, with all its containers (one restart together with new host mount groups). The role fails while the slice has
  no unit file, or when another drop-in on `user@<uid>.service` sets `Slice=`. Out of `user-<uid>.slice` the account
  loses systemd's per-user `TasksMax=33%`.
  `container-full` runs its containers in a slice and checks the user's systemd and the container's process are in
  it.
- `systemd_service`: `systemd_service_slice` (and `systemd_service_slice_prefix`), `Slice=` in the unit, with the same
  check. `systemd_service-full` runs its unit in a slice.
- `caddy`, `dufs`, `minecraft`, `immich`: `caddy_systemd_slice`, `dufs_systemd_slice`, `minecraft_systemd_slice` and
  `immich_systemd_slice` (one for all four Immich containers, which share an account), passed through to
  `container_systemd_slice`. Their `-full` scenarios run in a slice and check that the user's systemd is in it.
  `wireguard` gets none: WireGuard runs in the kernel, and `wg-quick@` is a oneshot that leaves no process in its
  cgroup, so a slice would limit nothing.
- `s3_mount`: `s3_mount_systemd_slice`, a `systemd_slice` slice for every mount's unit, passed through to
  `systemd_service_slice` (`Slice=` in the units, the same prefix and the same check that the slice exists). Changing
  it restarts the mounts. `s3_mount-full` runs its mounts in a slice and checks the `data` mount's unit is in it.
- `dufs`: `dufs_resources`, passed through to the container's `container_resources`, as in the other app roles.
  `dufs-full` sets `MemoryMax` and checks it took effect.

## 0.3.0

- New role `wireguard`: WireGuard on the host with wg-quick (`wg-quick@<wireguard_interface>`, default `wg0`, UDP
  `wireguard_port` 51820), files root-only in `/etc/wireguard`. Peers (`wireguard_peers`: `name`, `public_key`,
  `address`, optional `preshared_key`) reach the server's address (`wireguard_address`, default `10.13.13.1/24`) on
  `wireguard_allowed_ports` (`port`, `proto` tcp or udp; default none) and nothing else: wg-quick loads the role's
  nftables table `inet wireguard_<interface>`, which drops everything else from peers (the host's other addresses,
  `127.0.0.1` included) and forwards nothing to or from the interface. Apps stay on `127.0.0.1`; what peers should
  reach binds the VPN address (e.g. `caddy_bind_addresses`). The role doesn't touch or check
  the host's firewall: open the UDP port and the allowed ports on the interface yourself. The server key is given or generated once; each run prints the peers' client configs
  (`AllowedIPs` the server's address only). Playbook `afmigoo.selfhosted.wireguard`, checked by
  `afmigoo.selfhosted.verify`; Molecule scenarios `wireguard-defaults` and `wireguard-full` test through real tunnels
  that peers reach the allowed port and nothing else.
- `container`: every container's unit restarts after it stops or fails to start, without a start limit (only units
  with a required host mount did before, every 10 s), with exponential backoff from 5 s to 10 min over 10 steps
  (`RestartSteps=`, systemd 254 or newer); the count resets only on a manual start or restart. So a port published on
  an address that an interface brings up later, e.g. a VPN's at boot, fails to bind and the container comes up once
  the address is there; a running container keeps the port when the address goes away and comes back.
  `container-full` publishes a port on a dummy interface's address.
- `caddy`: `caddy_bind_addresses` (IPv4, default `[]`: every address), rendered as Caddy's `default_bind`. While one
  isn't up yet Caddy exits and the service retries. `caddy-full` binds loopback and a dummy address.
- `caddy`: no longer checks ufw (a host firewalled with nftables or iptables failed or passed it wrongly). Opening
  Caddy's ports is up to you; the `net.ipv4.ip_unprivileged_port_start` check stays.
- `container`: `container_resources`, a dict of systemd resource-control directives (e.g. `{MemoryMax: 2G, CPUQuota:
  200%}`) written as `<key>=<value>` lines into the unit's `[Service]` section, before `container_service_extra`. No
  mapping to anything else; see `man systemd.resource-control` for directive names. `container-full` sets
  `MemoryMax` and checks it took effect.
- `caddy`, `minecraft`: `caddy_resources` and `minecraft_resources`, passed through to their container's
  `container_resources`. `caddy-full` and `minecraft-full` set `MemoryMax` and check it took effect.
- `immich`: `immich_server_resources`, `immich_ml_resources`, `immich_db_resources` and `immich_redis_resources`,
  each passed through to that container's `container_resources`. `immich-full` sets `MemoryMax` on the server
  container and checks it took effect.
- `immich`: `immich_user_groups`, existing host groups `immich_user` also joins (e.g. an `s3_mount` group shared
  read-only with other local accounts), kept inside the server container with `PodmanArgs=--group-add keep-groups`
  (machine learning doesn't need them; it only reads previews through the server's API). Set once before any
  container starts, so even the first one has them.
- New role `dufs`: the dufs file server (web UI and WebDAV, `docker.io/sigoden/dufs:v0.47.0`, the first release with
  its security batch's fixes) run with `container` as `dufs_user` (default `selfhosted-dufs`), published on
  `dufs_listen_address:<dufs_port>` (default `127.0.0.1:8080`, `0.0.0.0` for all interfaces) only. One instance
  serves one root, `dufs_serve_path` (default `/srv/data`),
  with `dufs_host_mounts` passed to `container_host_mounts` (e.g. an `s3_mount` bucket with `group: selfhosted-s3`).
  Accounts come from `dufs_users` (`name`, `password_hash`, `paths`, `read_write`), required, with SHA-512 crypt
  hashes only (`$6$salt$hash` or `$6$rounds=N$salt$hash`, asserted against crypt(3)'s shape); everything goes into a
  0600 `config.yaml`, never on a command line, and a change restarts the service. Uploads are on; overwriting, moving and deleting need `dufs_allow_delete` (default false),
  though `read_write` accounts can still append to existing files;
  search and zip downloads (`dufs_allow_search`, `dufs_allow_archive`) are off by default because both walk the whole
  tree per request, which on a bucket costs a LIST per folder (and a GET per file for zip). The image has no `USER`, so
  dufs runs as the container's root, the service account on the host, without a `User=` override. Playbook
  `afmigoo.selfhosted.dufs`, and `afmigoo.selfhosted.verify` checks it. Molecule scenarios `dufs-defaults` and
  `dufs-full` on a tmpfs host mount, with one account's hash carrying a `rounds=N` field.
- New playbook `afmigoo.selfhosted.dufs_from_scratch`: `afmigoo.provision.base`, `harden` and `podman` on a fresh host,
  then `dufs`.
- README: sharing one bucket between dufs and Immich, as a main bucket (one `s3_mount`, served read-write by dufs and
  given to Immich read-only through `immich_external_libraries` as one watched external library), with Immich's own
  folders kept on local disk and uploads to Immich refused (storage quota 0 per user, optionally a Caddy rule on the
  upload endpoints). Separate buckets or prefixes remain the simple setup when nothing is shared.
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
  networks, hiding the account's network configs ("network not found"). The `container-full` scenario also runs two
  containers of one account on a network.
- `immich`: new role. Immich (server, machine learning, Postgres with VectorChord, Valkey; `v3.4.2`, images pinned
  as in that release's `docker-compose.yml`) as four containers of one account on a private network, the server
  published on `immich_listen_address:immich_port` (`127.0.0.1:2283` by default) for a local reverse proxy. Media in
  `immich_media_dir` (`/srv/<name>`, mounted at `/data`); each folder's `immich_<folder>_dir` can move it elsewhere,
  with a mount of its own. The role creates missing directories only and never changes an existing one's owner or
  mode. The system config is rendered from the role's defaults (integrity checks, library scan and file watching
  off; storage template, nightly tasks, database dump and machine learning on) and `immich_config`.
  `immich_external_libraries` mounts host directories read-only into the server. `immich_server_env`,
  `immich_ml_env`, `immich_postgres_env` and `immich_redis_env` are combined over each container's environment.
  Machine learning listens on `IMMICH_HOST=0.0.0.0`, so it also starts on a kernel without IPv6. Scenarios
  `immich-defaults` and `immich-full`, and the `immich` playbook.
- `immich_from_scratch` playbook (base setup, hardening, podman and Immich), with the `playbook-immich_from_scratch`
  scenario.
- `caddy`: `caddy_modules`, a list of Caddy modules (Go modules, optionally `@version`) built into the image with
  `xcaddy`. `caddy_acme_dns`'s module is still added by itself, so existing configs build the same image. The image
  is rebuilt, and Caddy restarted, when the module list changes; without modules the role pulls `caddy_image` as
  before. The `verification` entry point checks each module is built in (`caddy list-modules --packages`). A
  module's own config goes in a site's existing `extra` raw lines, so the role carries no logic for any particular
  module; the README has `caddy_modules` + `extra` recipes for per-IP rate limiting with
  [caddy-ratelimit](https://github.com/mholt/caddy-ratelimit) on the Immich login and a dufs site. `caddy-full` also
  builds `caddy-ratelimit` and checks a rate limit.
- `container`: a running container keeps its copy of a FUSE mount after the mount's unit restarts or crashes
  ("Transport endpoint is not connected"). A `container_host_mounts` entry's new `unit` names the system unit that
  provides the mount (default `selfhosted-s3-<name>.service` for `/srv/s3/<name>`, an `s3_mount` mount; none for other
  paths, or with `""`); the role writes a root-owned drop-in
  `/etc/systemd/system/<unit>.d/50-<container_user>.<container_name>.conf` that stops the container (blocking) whenever
  the unit stops, also after a crash, and starts it once the unit is up, and reloads systemd without restarting the
  unit. A drop-in on a unit that no longer provides one of the container's mounts is removed. `require_mountpoint`
  stays what keeps the container off the empty directory at boot. The `verification` entry point takes
  `container_host_mounts` and checks the units loaded the drop-ins. `container-full` puts the drop-in on a stand-in
  unit.
- `s3_mount`: `ExecStopPost=` unmounts too, so a crashed rclone's dead mount is cleared at once, before the containers
  that use it are stopped, instead of on the next start. The changed unit restarts each mount once on the next run.
- `s3_mount`: an entry's `group` (default `selfhosted-s3`, as before) sets rclone `--gid`; unlike `owner`, the role
  creates a missing group itself (a system group, as it already does for `selfhosted-s3`). This is the normal way to
  share a mount: a container joins it with `container_host_mounts`' own `group` key, or another service's account by
  hand (e.g. `afmigoo.selfhosted.immich`'s new `immich_user_groups`). An entry's `owner` makes its files and
  directories show as owned by that existing account (rclone `--uid`) instead of `selfhosted-s3`; `group` and modes
  stay. For apps that must own their files, e.g. to set their modification times, which sharing a mount by `group`
  doesn't allow (tested: a group member's `touch -d` gets "Operation not permitted", `touch` to now is fine), a
  writable Immich folder on a mount takes `owner: selfhosted-immich` instead. Unlike `group`, the account must
  already exist, or the run fails (check mode only reports it). An entry's `umask` (default `"002"`, as before) sets
  rclone `--umask`; `"007"` keeps other local accounts out of the files. The docs now say `cache_max_size` is a soft
  cap. The loops over the entries no longer show their secret keys with `-v`.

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
