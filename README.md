# afmigoo.selfhosted

Ansible collection to run self-hosted services on Debian 13 and Ubuntu (24.04,
26.04) as rootless podman containers: one system user per service, each
container a Quadlet unit in that user's systemd.

## Table of contents

- [Overview](#overview)
  - [Roles](#roles)
  - [Playbooks](#playbooks)
- [Install](#install)
- [Usage](#usage)
  - [Minecraft](#minecraft)
  - [S3 mounts](#s3-mounts)
  - [dufs](#dufs)
  - [Immich](#immich)
  - [Caddy](#caddy)
  - [WireGuard](#wireguard)
  - [Systemd slices](#systemd-slices)
  - [Container (for app roles)](#container-for-app-roles)
  - [Systemd service (for host services)](#systemd-service-for-host-services)
- [Development](#development)

## Overview

### Roles

| Role | What it does |
|------|--------------|
| [`afmigoo.selfhosted.container`](#container-for-app-roles) | Library role for the app roles: one rootless podman container as a Quadlet unit under its own service account |
| [`afmigoo.selfhosted.systemd_service`](#systemd-service-for-host-services) | Library role for host services: one systemd system unit under its own system account |
| [`afmigoo.selfhosted.systemd_slice`](#systemd-slices) | Systemd slices with resource limits, for containers and host services to run in |
| [`afmigoo.selfhosted.s3_mount`](#s3-mounts) | S3 buckets mounted on the host with rclone, for containers to use |
| [`afmigoo.selfhosted.dufs`](#dufs) | dufs file server (web UI and WebDAV) |
| [`afmigoo.selfhosted.immich`](#immich) | Immich photo server |
| [`afmigoo.selfhosted.caddy`](#caddy) | Caddy reverse proxy with automatic HTTPS |
| [`afmigoo.selfhosted.wireguard`](#wireguard) | WireGuard VPN that lets its peers reach chosen ports on the server |
| [`afmigoo.selfhosted.minecraft`](#minecraft) | Paper or Fabric Minecraft server |

Every role is opt-in: it does nothing unless `<role>_enable: true`. Options are
documented in each role's `meta/argument_specs.yml` (`ansible-doc -t role
afmigoo.selfhosted.<role>`). Each role also has a `verification` entry point
(`tasks_from: verification`).

The container-based roles need podman >= 4.4 (Quadlet) on the host and don't install it;
`afmigoo.provision.podman` does. `container` installs `acl`: when Ansible logs in
as a user other than root, it needs `setfacl` to run tasks as the service user. Debian 12 is
not supported: its podman 4.3 has no Quadlet. Roles never pull in other roles
as dependencies, so playbooks order them; app roles include `container`
themselves. With the `<app>` playbooks, opening ports in the firewall is up to
you (e.g. `harden_ufw_allowed_ports` in `afmigoo.provision.harden`); the
`<app>_from_scratch` playbooks open the app's port themselves.

### Playbooks

| Playbook | Roles |
|----------|-------|
| `afmigoo.selfhosted.minecraft` | `minecraft` |
| `afmigoo.selfhosted.minecraft_from_scratch` | `afmigoo.provision.base`, `harden` and `podman`, then `minecraft` |
| `afmigoo.selfhosted.systemd_slice` | `systemd_slice` |
| `afmigoo.selfhosted.s3_mount` | `s3_mount` |
| `afmigoo.selfhosted.dufs` | `dufs` |
| `afmigoo.selfhosted.dufs_from_scratch` | `afmigoo.provision.base`, `harden` and `podman`, then `dufs` |
| `afmigoo.selfhosted.immich` | `immich` |
| `afmigoo.selfhosted.immich_from_scratch` | `afmigoo.provision.base`, `harden` and `podman`, then `immich` |
| `afmigoo.selfhosted.caddy` | `caddy` |
| `afmigoo.selfhosted.wireguard` | `wireguard` |
| `afmigoo.selfhosted.verify` | the `verification` entry point of every role but the library roles (`container`, `systemd_service`) whose `<role>_enable` is true |

Each app has two playbooks: `<app>` applies only its role and expects podman
on the host already, and `<app>_from_scratch` installs what the role needs first (with
roles from `afmigoo.provision`, which this collection depends on), then runs
`<app>`. They target `all` unless `selfhosted_hosts` is set, and enable their
roles themselves.

The `<app>_from_scratch` playbooks start like `afmigoo.provision.basic_hardening`: the
`base` role (the apt cache and a few packages), then hardening: DNS (by
default 1.1.1.1 and 8.8.8.8), IPv6 off, devsec OS and SSH hardening, and ufw
with only ssh and the app's port open (Caddy's 80 and 443 for dufs; none for Immich, which listens on 127.0.0.1). The first run reboots the host. Pass `-e harden_enable=false` to skip it; extra vars are
needed because the playbook sets `harden_enable: true` as a play var, which
beats inventory. Setting `harden_ufw_allowed_ports` with `-e` replaces the
app's port, so list it there too.

```sh
ansible-playbook afmigoo.selfhosted.minecraft_from_scratch -e minecraft_eula=true -e selfhosted_hosts=minecraft
```

## Install

```sh
ansible-galaxy collection install git+https://github.com/afmigoo/ansible-collection-selfhosted.git
```

or in `requirements.yml`:

```yaml
collections:
  - name: https://github.com/afmigoo/ansible-collection-selfhosted.git
    type: git
    version: main
```

Its dependency `containers.podman` is installed with it.

## Usage

### Minecraft

Runs a Paper or Fabric server in a container it builds itself. Install podman
with `afmigoo.provision` first.

```yaml
- name: Minecraft server
  hosts: minecraft
  gather_facts: false
  become: true
  vars:
    podman_enable: true
    minecraft_enable: true
    minecraft_eula: true            # you accept https://aka.ms/MinecraftEULA
    minecraft_memory: 3G
    minecraft_port: 25565
    minecraft_properties:
      motd: My server
      max-players: 10
  roles:
    - role: afmigoo.provision.podman
    - role: afmigoo.selfhosted.minecraft
```

- Only the keys in `minecraft_properties` are managed; the server keeps the
  rest of `server.properties`. `server-port` stays 25565 inside the container,
  `minecraft_port` is the host side.
- Switching `minecraft_backend` (default `paper`, or `fabric`) on an existing
  world hides the Nether and the End until you move them yourself: the two
  backends keep them in different folders.
- The role never deletes a mod's jar, so removing one from `minecraft_backend_spec.mods`
  leaves it in place; `mods` is empty by default, so most mods also need Fabric
  API listed.
- Manage the server as its account (no login shell), the container and unit
  keeping the plain name `minecraft`:
  `sudo -u selfhosted-minecraft XDG_RUNTIME_DIR=/run/user/$(id -u selfhosted-minecraft) systemctl --user status minecraft`.
- RCON listens on 25575 inside the container only; the container gets the
  password as `MCRCON_PASS`, so `mcrcon` needs no `-p`.

All options: `ansible-doc -t role afmigoo.selfhosted.minecraft`.

### S3 mounts

Mounts S3 buckets on the host with rclone, for containers (or `dufs`/`immich`
directly) to read and write like a local directory.

```yaml
- name: S3 mounts
  hosts: storage
  gather_facts: false
  become: true
  vars:
    s3_mount_enable: true
    s3_mount_buckets:
      - name: photos                    # /srv/s3/photos, unit selfhosted-s3-photos.service
        bucket: photos
        provider: Cloudflare            # default Other
        endpoint: https://<account id>.r2.cloudflarestorage.com
        access_key_id: "{{ vault_r2_access_key_id }}"
        secret_access_key: "{{ vault_r2_secret_access_key }}"
        cache_max_size: 20G             # required: local disk for the VFS cache
  roles:
    - role: afmigoo.selfhosted.s3_mount
```

- The bucket must already exist (the remote doesn't try to create one;
  bucket-scoped R2 tokens couldn't anyway); credentials live only in the
  unit's root-only env file.
- `cache_max_size` is a soft cap: rclone never evicts files that are open or
  not uploaded yet, so a large import, or the S3 side being down, grows the
  cache past it. Leave headroom, and never clear a cache (or set an entry
  `state: absent`) while uploads are pending — it holds the only copy.
- Files default to group `selfhosted-s3`, mode 0664/0775 (`umask: "002"`):
  share a mount with a container via that `group`. Use `owner` instead when
  the app must set its own files' modification times (Immich does); unlike
  `group`, that account must already exist, or the role fails.
- Stopping a unit unmounts it (up to 5 minutes for pending uploads); a crash
  instead clears the dead mount and restarts the unit in 5 seconds.
- `s3_mount_systemd_slice` moves every mount's unit into a slice from
  `systemd_slice` (see Systemd slices); changing it restarts the mounts, and
  with them the containers that use them.

All options: `ansible-doc -t role afmigoo.selfhosted.s3_mount`.

### dufs

`dufs` (`docker.io/sigoden/dufs:v0.47.0`) is a web UI and WebDAV file server,
serving one root (`dufs_serve_path`) to the accounts in `dufs_users`.

```yaml
- name: dufs on an S3 bucket
  hosts: storage
  gather_facts: false
  become: true
  vars:
    s3_mount_enable: true
    s3_mount_buckets: [...]                 # as above, e.g. files
    dufs_enable: true
    dufs_host_mounts:                       # required; passed to container_host_mounts
      - host: /srv/s3/files
        path: /srv/data
        read_only: false                    # default true
        group: selfhosted-s3
    dufs_users:                             # required
      - name: me
        password_hash: "{{ vault_dufs_me_hash }}"   # openssl passwd -6: "$6$..." only
        read_write: true                    # default false: read-only
  roles:
    - role: afmigoo.selfhosted.s3_mount
    - role: afmigoo.selfhosted.dufs
```

- Listens on `dufs_listen_address:dufs_port` (`127.0.0.1:8080` by default)
  only; put a reverse proxy such as `caddy` in front for TLS — hashed
  passwords make dufs fall back to Basic auth, so the password crosses the
  wire with every request otherwise.
- `dufs_users` is required: without accounts dufs lets everyone read and
  write. Password hashes must be SHA-512 crypt (`openssl passwd -6`); any
  other format is refused.
- Uploads are on by default; `dufs_allow_delete` is also needed to overwrite
  or move a file, but a `read_write` account can still append to, or write
  into an empty, existing file without it.
- `dufs_allow_search` and `dufs_allow_archive` are off by default: both walk
  the whole tree (a LIST per folder on a bucket mount), and a zip download
  also reads every file in it.
- One instance serves one root; for a second root with its own accounts, run
  the role again with another `dufs_name` and `dufs_port`. See
  [sharing a bucket with Immich](docs/s3-storage.md) to serve the same
  bucket from both.

All options: `ansible-doc -t role afmigoo.selfhosted.dufs`.

### Immich

Runs Immich (`v3.4.2`) as four containers — server, machine learning,
Postgres and Valkey — of one system account, on a private podman network;
only the server publishes a port.

```yaml
- name: Immich
  hosts: photos
  gather_facts: false
  become: true
  vars:
    immich_enable: true
    immich_db_password: "{{ vault_immich_db_password }}"   # required, 16+ letters and digits
    # immich_media_dir: /srv/immich         # default; mounted at /data
    # immich_external_libraries:            # read-only, added as External Libraries by hand
    #   - {host: /mnt/archive, path: /external/archive}
  roles:
    - role: afmigoo.selfhosted.immich
```

- Only the server publishes a port, `immich_listen_address:immich_port`
  (`127.0.0.1:2283` by default); put `caddy` in front of it.
- `immich_media_dir` holds `library` (the originals), `upload`, `thumbs`,
  `encoded-video`, `profile` and `backups`; any of them can be moved to its
  own mount with `immich_<folder>_dir`. The role creates a missing directory
  but never changes an existing one's owner or mode.
- The system config is deep-merged from `immich_config` into a file the
  server reads; a change restarts it and makes Immich's own settings page
  read-only. The scheduled external-library scan is off, so scan a new one by
  hand after adding files.
- Machine learning needs `IMMICH_HOST=0.0.0.0` to start on a kernel without
  IPv6 (the role sets it). Immich wants 6 GB of memory with it enabled, 4 GB
  without; turning it off later leaves the container running until you stop
  it.
- See [folders and external libraries on S3](docs/s3-storage.md) to put
  Immich's media on `s3_mount` buckets, including sharing a bucket with
  `dufs`.

All options: `ansible-doc -t role afmigoo.selfhosted.immich`.

### Caddy

Caddy (`docker.io/library/caddy:2.11.9`) reverse-proxies `caddy_sites` with
automatic HTTPS, on the host network.

```yaml
- name: Caddy
  hosts: storage
  gather_facts: false
  become: true
  vars:
    caddy_enable: true
    caddy_acme_email: admin@example.com     # required
    caddy_sites:
      - address: files.example.com          # or several, comma-separated; may carry a port
        upstream: 127.0.0.1:8080            # TCP on 127.0.0.1 only
  roles:
    - role: afmigoo.selfhosted.caddy
```

- Needs `net.ipv4.ip_unprivileged_port_start` at or below 80 (rootless Caddy
  can't bind lower); the role fails before touching anything otherwise (e.g.
  `harden_os_sysctl_overwrite` in `afmigoo.provision.harden`). It doesn't
  touch the firewall — open 80 and 443 yourself (plus UDP for HTTP/3).
- HTTP (80) is always on, for ACME and redirects; HTTPS defaults to 443
  (`caddy_https_port` for another one, written into site addresses that have
  none of their own).
- `caddy_bind_addresses` restricts every port to the given IPv4 addresses
  (e.g. a WireGuard address); one an interface brings up later isn't there at
  boot, so Caddy retries with backoff until it is.
- Names the CA can't reach over HTTP (e.g. pointing into a VPN) need
  `caddy_acme_dns` for DNS-01; it rebuilds the image with the provider's
  module, a few minutes and about 1 GiB of memory, like any `caddy_modules`
  change.
- A new Caddyfile is checked with `caddy validate` before it replaces the
  running one, so a bad change never reaches Caddy; a good one reloads
  without a restart.

All options: `ansible-doc -t role afmigoo.selfhosted.caddy`. See
[Caddy recipes](docs/caddy-recipes.md) for rate limiting.

### WireGuard

Brings up a WireGuard interface whose peers reach only chosen ports of the
server's own VPN address, and nothing else.

```yaml
- name: WireGuard
  hosts: storage
  gather_facts: false
  become: true
  vars:
    wireguard_enable: true
    wireguard_endpoint: vpn.example.org     # only for the client configs the role prints
    wireguard_peers:
      - name: phone
        public_key: "..."                   # wg pubkey on the device
        address: 10.13.13.2                 # in the VPN subnet
    wireguard_allowed_ports:                # default []: peers reach nothing
      - {port: 443, proto: tcp}
    # Caddy serves the peers only, on the VPN address
    caddy_enable: true
    caddy_acme_email: admin@example.com
    caddy_bind_addresses: [10.13.13.1]
    caddy_sites:
      - address: photos.example.com         # a DNS record pointing at 10.13.13.1
        upstream: 127.0.0.1:2283
  roles:
    - role: afmigoo.selfhosted.wireguard    # first: Caddy needs the address to be up
    - role: afmigoo.selfhosted.caddy
```

- The role doesn't touch the firewall: allow `wireguard_port` over UDP and
  each allowed port on the interface yourself (e.g. `ufw allow 51820/udp`,
  `ufw allow in on wg0 to 10.13.13.1 port 443 proto tcp`).
- With the default `wireguard_allowed_ports: []` the tunnel comes up but
  every packet from a peer is dropped; peers never reach each other or
  anything beyond the server's own VPN address (no forwarding). IPv4 only.
- `wireguard_private_key` is generated once and kept on the host if left
  unset; back it up, since a new key means new client configs. Setting it
  later replaces a generated key (kept as a dated backup).
- Anything that flushes the whole nftables ruleset (`nft flush ruleset`,
  Debian's stock `nftables.service`) removes the role's table until
  `wg-quick@wg0` restarts.
- Run `wireguard` before roles that bind the VPN address (e.g. `caddy`):
  nothing orders a rootless container's unit after a system unit, so it just
  retries with backoff until the address is up.

All options: `ansible-doc -t role afmigoo.selfhosted.wireguard`.

### Systemd slices

A slice is a node in the kernel's cgroup tree that limits everything under
it; containers (`container_systemd_slice`) and host services
(`systemd_service_slice`) join one by name. `systemd_slice` writes slices of
its own, or drop-ins on slices systemd already has.

```yaml
- name: Systemd slices
  hosts: storage
  gather_facts: false
  become: true
  vars:
    systemd_slice_enable: true
    systemd_slice_slices:
      # Slices systemd already has get a drop-in (unit: the full unit name)
      - unit: system.slice                  # sshd, journald, s3_mount and the other host services
        resources: {CPUWeight: 400, MemoryLow: 512M}
      # Slices of the role's own get a unit file, selfhosted-<name>.slice
      - name: media                         # selfhosted-media.slice
        resources: {MemoryMax: 6G, IOWeight: 50}   # IOWeight only with an IO scheduler that honours it (BFQ)
      - name: media-photos                  # selfhosted-media-photos.slice, a child of media
        resources: {MemoryMax: 4G}
    # Then, in the app roles' vars (the name without the prefix):
    immich_systemd_slice: media-photos
    dufs_systemd_slice: media
  roles:
    - role: afmigoo.selfhosted.systemd_slice   # first: the app roles check their slice exists
    - role: afmigoo.selfhosted.immich
    - role: afmigoo.selfhosted.dufs
```

- A dash in a `name` makes it a child of the slice named by what comes
  before it (`media-photos` under `media`); every slice of the role's own
  sits under the made-up `selfhosted.slice` (give that limits with
  `unit: selfhosted.slice`). A `name` whose unit systemd already has must be
  given as `unit` instead, and `container_systemd_slice` /
  `systemd_service_slice` / `s3_mount_systemd_slice` must each name a slice
  this role already wrote, or the role using it fails.
- `state: absent` fails while anything would end up in an implicit slice
  without limits (a loaded unit, or a child slice's unit file); move those
  first.
- IO directives (`IOWeight=`, ...) work only on slices and `systemd_service`
  units, not in a container's own `container_resources`; put them on the
  container's slice instead.
- See [resource-limit profiles](docs/resource-limits.md) for how to size a
  host's slices and for the parent/child hierarchy.

All options: `ansible-doc -t role afmigoo.selfhosted.systemd_slice`.

### Container (for app roles)

`container` does nothing alone: it's the library role an app role includes
once per container, with its inputs as `vars:` and `apply: tags:` so the
app's tags reach it.

```yaml
- name: Run the app container
  ansible.builtin.include_role:
    name: afmigoo.selfhosted.container
    apply:
      tags: [myapp]
  vars:
    container_enable: true
    container_name: myapp                       # container and unit name
    container_image: docker.io/library/nginx:1.29
    container_ports: ["8080:80/tcp"]
    container_bind: 127.0.0.1                   # default 0.0.0.0
    container_volumes: ["/var/lib/selfhosted/myapp/data:/data"]
    container_restart: "{{ __myapp_config is changed }}"   # restart for the app's own config files
  tags: [myapp]
```

- One `include_role` per container, not a loop over them: a looped
  `include_role`'s handlers see only the last item's variables, so they'd
  restart the wrong container. Several containers can share one account
  (same `container_user`/`container_home`) and a private network
  (`container_network`) to reach each other by `container_name`.
- `container_host_mounts` is for host paths that are mountpoints of their
  own (e.g. an `s3_mount` bucket): a mount that comes up or comes back after
  the container started still reaches it, and (with `unit` set, the default
  for `/srv/s3/<name>`) the container stops and restarts with the mount's
  unit, so it never keeps a dead copy.
- `container_systemd_slice` moves the whole account's systemd into that
  slice — every container of the account, since the slice holds
  `user@<uid>.service` itself — restarting it when it isn't there yet; calls
  that share an account must agree on the slice.
- Every unit restarts on failure with growing backoff (5 s up to 10 min, no
  limit); `systemctl --user restart` resets the count. The same backoff
  covers a port, or a host mount, that an interface brings up only later.
- Needs podman ≥ 4.4 (Quadlet) on the host and doesn't install it; it does
  install `acl`, whose `setfacl` Ansible needs to run as the service user
  when it logs in as someone else.

All options: `ansible-doc -t role afmigoo.selfhosted.container`.

### Systemd service (for host services)

`systemd_service` is `container`'s host-side counterpart, for services that
must run outside a container (e.g. a FUSE mount); a role includes it once
per unit.

```yaml
- name: Run the host service
  ansible.builtin.include_role:
    name: afmigoo.selfhosted.systemd_service
    apply:
      tags: [myservice]
  vars:
    systemd_service_enable: true
    systemd_service_name: myservice                    # unit /etc/systemd/system/myservice.service
    systemd_service_unit: [After=network-online.target, Wants=network-online.target]
    systemd_service_service:                            # after User=, Group=, Restart=on-failure, RestartSec=5
      - Type=notify
      - ExecStart=/usr/bin/myservice --listen 127.0.0.1:9000
    systemd_service_secret_env: {API_TOKEN: "{{ vault_myservice_token }}"}   # /etc/selfhosted/myservice.env, 0600
  tags: [myservice]
```

- `%` and `$` in `Exec` lines need doubling (`%%`, `$$`) to reach the command
  literally; a later single-value setting in `systemd_service_service`
  overrides the role's own default.
- systemd reads the env file as root before it drops to `User=`, so the
  service user itself can't read its own secrets.
- A changed unit or env file restarts the service; `systemd_service_state:
  absent` only stops, disables and removes the unit and env file, keeping
  the user and its home (other units may share them).
- `systemd_service_slice` needs that slice's unit file to exist already
  (see Systemd slices), or the role fails.

All options: `ansible-doc -t role afmigoo.selfhosted.systemd_service`.

## Development

```sh
python3 -m venv .venv && . .venv/bin/activate   # or a pyenv env named as in .python-version
make install    # pip packages and collections
make lint       # ansible-lint (production profile)
make test       # every Molecule scenario (needs vagrant-libvirt)
```

`make` lists every target. See [AGENTS.md](AGENTS.md) for scenario details,
VM sizing and the collection's development conventions.
