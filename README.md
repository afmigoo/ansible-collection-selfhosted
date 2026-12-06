# afmigoo.selfhosted

Ansible collection to run self-hosted services on Debian 13 and Ubuntu (24.04,
26.04) as rootless podman containers: one system user per service, each
container a Quadlet unit in that user's systemd.

## Contents

### Roles

| Role | What it does |
|------|--------------|
| `afmigoo.selfhosted.container` | Library role for the app roles: one container per call; several calls may share one account (`container_home`), a private Quadlet network and unit ordering. Creates the service account `container_user` (default `selfhosted-<name>`, home `container_home`, default `container_base_dir/<name>`, default base dir `/var/lib/selfhosted`) with a subuid/subgid range and lingering, pulls or builds the image as that user, writes the Quadlet unit and starts it |
| `afmigoo.selfhosted.systemd_service` | Library role for services that run on the host: one systemd system unit per call, under its own system account (default `selfhosted-<name>`), from the caller's raw `[Unit]` and `[Service]` lines, with secrets in a root-only EnvironmentFile; `state: absent` removes it |
| `afmigoo.selfhosted.s3_mount` | Mounts S3 buckets (any S3-compatible backend, e.g. Cloudflare R2) on the host at `/srv/s3/<name>` with the distro's rclone and a full VFS cache, one systemd unit per bucket via `systemd_service`, for containers to use through `container_host_mounts` |
| `afmigoo.selfhosted.immich` | Immich photo server: server, machine learning, Postgres and Valkey as four containers of one account on a private network, server on `127.0.0.1:2283` for a reverse proxy; originals, thumbnails, encoded videos and database dumps on `s3_mount` buckets by default, everything else local; system config rendered from variables |
| `afmigoo.selfhosted.caddy` | Caddy as the host's only reverse proxy and TLS terminator (automatic HTTPS), rootless on the host network via `container`: HTTP on 80, HTTPS on `caddy_https_port`, one site per `caddy_sites` entry proxying to 127.0.0.1; checks, never sets, the unprivileged port sysctl and ufw |
| `afmigoo.selfhosted.minecraft` | Paper or Fabric Minecraft server. Builds its image on the host (mcrcon from source, Eclipse Temurin 25 JRE; the Paper jar or the Fabric installer checked against its sha256), downloads Fabric mods, manages `eula.txt` and chosen `server.properties` keys, runs it with `container` |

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
| `afmigoo.selfhosted.s3_mount` | `s3_mount` |
| `afmigoo.selfhosted.immich` | `immich` (its `user` entry point), `s3_mount`, then `immich` |
| `afmigoo.selfhosted.caddy` | `caddy` |
| `afmigoo.selfhosted.verify` | the `verification` entry point of every app role whose `<role>_enable` is true |

Each app has two playbooks: `<app>` applies only its role and expects podman
on the host already, and `<app>_from_scratch` installs what the role needs first (with
roles from `afmigoo.provision`, which this collection depends on), then runs
`<app>`. They target `all` unless `selfhosted_hosts` is set, and enable their
roles themselves.

The `<app>_from_scratch` playbooks start like `afmigoo.provision.basic_hardening`: the
`base` role (the apt cache and a few packages), then hardening: DNS (by
default 1.1.1.1 and 8.8.8.8), IPv6 off, devsec OS and SSH hardening, and ufw
with only ssh and the app's port open. The first run reboots the host. Pass `-e harden_enable=false` to skip it; extra vars are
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

Install podman with `afmigoo.provision`, then run the server:

```yaml
- name: Minecraft server
  hosts: minecraft
  gather_facts: false
  become: true
  vars:
    podman_enable: true
    minecraft_enable: true
    minecraft_eula: true            # you accept https://aka.ms/MinecraftEULA
    minecraft_backend: fabric       # default paper
    minecraft_backend_spec:         # merged over the backend's pinned defaults
      loader_version: "0.20.1"
      mods:
        - url: https://cdn.modrinth.com/data/P7dR8mSH/versions/Zns5SSRA/fabric-api-0.166.2%2B26.3.jar
          sha256: e8acacc7836f39237c83c2a664b039647ee36f93822797acc40cda44666002ea   # optional
    minecraft_memory: 3G
    # minecraft_resources:          # limits of the container, see Resource limits
    #   memory_high: 3584M          # above minecraft_memory: the JVM needs more than its heap
    #   memory_max: 4G
    minecraft_port: 25565
    minecraft_properties:
      motd: My server
      max-players: 10
      difficulty: normal
    minecraft_enable_rcon: true
    minecraft_rcon_password: "{{ vault_minecraft_rcon_password }}"
  roles:
    - role: afmigoo.provision.podman
    - role: afmigoo.selfhosted.minecraft
```

The world and config live in `/var/lib/selfhosted/minecraft/data`, owned by
the `selfhosted-minecraft` system account (`minecraft_user`, namespaced by
default so it can't collide with another account). Only the keys in
`minecraft_properties` are managed (the server rewrites `server.properties` and
keeps the rest); changing one restarts the server. `server-port` stays 25565
inside the container, `minecraft_port` is the host side.

`minecraft_backend_spec` overrides single keys of the backend's defaults; a key
the backend doesn't have fails the role. Paper takes `url` and `sha256` of the
server jar. Fabric takes `game_version`, `loader_version`, `installer_version`
and `installer_sha256` (the installer runs while the image builds), quoted as
strings, and `mods`. Both take `template`, the Containerfile template
(`Containerfile.paper.j2` or `Containerfile.fabric.j2` in the role), and
`template_args`, a dict of extra variables for it, so you can build the image
from your own template. A changed spec rebuilds the image and restarts the
server (`ansible-doc -t role afmigoo.selfhosted.minecraft` lists the defaults).

Each mod is downloaded to `data/mods` under the URL's file name, checked
against its `sha256` when given; without one an existing file is kept. The role
never deletes jars, so removing a mod from the list leaves its jar in place, and
jars you add by hand stay. A download restarts the server. `mods` is empty by
default, so most mods also need Fabric API listed.

Paper and Fabric keep the Nether and the End in different folders, so switching
`minecraft_backend` on an existing world hides those dimensions until you move
them yourself.

Manage the server as its account (it has no login shell); the container and
unit keep the plain name `minecraft`:

```sh
sudo -u selfhosted-minecraft XDG_RUNTIME_DIR=/run/user/$(id -u selfhosted-minecraft) systemctl --user status minecraft
sudo -u selfhosted-minecraft XDG_RUNTIME_DIR=/run/user/$(id -u selfhosted-minecraft) journalctl --user -u minecraft -f
sudo -u selfhosted-minecraft XDG_RUNTIME_DIR=/run/user/$(id -u selfhosted-minecraft) podman exec minecraft mcrcon list   # with RCON
```

RCON listens on 25575 inside the container only; the container gets the
password as `MCRCON_PASS`, so `mcrcon` needs no `-p`.

### S3 mounts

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
        # region: us-east-1             # default
        access_key_id: "{{ vault_r2_access_key_id }}"
        secret_access_key: "{{ vault_r2_secret_access_key }}"
        cache_max_size: 20G             # required: local disk for the VFS cache
        # prefix: ""                    # mount only a path inside the bucket
        # read_only: false
        # owner: selfhosted-myapp       # files show as this account's (default selfhosted-s3)
        # umask: "007"                  # quoted; other users can't read (default "002": they may)
        # rclone_args:                  # rclone mount options over the role's defaults
        #   dir_cache_time: 5m          # --dir-cache-time=5m (default 1m)
        #   vfs_write_back: 30s         # --vfs-write-back=30s
        #   vfs_fast_fingerprint: true  # a bare flag
        #   vfs_cache_max_age: false    # drops a default (24h)
        # state: absent                 # remove the unit, env file and cache
  roles:
    - role: afmigoo.selfhosted.s3_mount
```

The role installs the distro's `rclone` and `fuse3` and runs each mount as
the system account and group `selfhosted-s3` with `--vfs-cache-mode full`
(cache in `/var/cache/selfhosted-s3/<name>`, files dropped after 24 hours)
and a one-minute directory cache, so objects added behind its back show up
within a minute. `cache_max_size` is a soft cap: rclone never evicts files
that are open or not uploaded yet, so a large import, or the S3 side being
down or refusing the key, grows the cache by everything still waiting. Leave
headroom for the largest batch you write at once, and don't delete a cache
(or set the entry `state: absent`) while uploads are pending: until they're
uploaded, the cache holds the only copy. Files show as `selfhosted-s3`'s with
mode 0664 (directories 0775, `umask: "002"`): its group may write, and every
local account may read. `umask: "007"` (0660 and 0770) shuts out everyone but
the owner and the group; use it for private data. A container gets in with
`container_host_mounts` and `group: selfhosted-s3`.

`rclone_args` tunes the rest of `rclone mount`: it is combined over the
role's defaults (`vfs_cache_max_age: 24h`, `dir_cache_time: 1m`), each key
rendered as `--key-with-dashes=value`, `true` as a bare flag, and `false` or
null leaving the option out. The flags the layout above depends on (cache
mode and dir, `--allow-other`, `--default-permissions`, uid, gid, umask
(set it with `umask`), `--read-only`, `--vfs-cache-max-size`) are rendered by the role; nothing
stops you from repeating one in `rclone_args`, where it wins, but the mount
may then no longer behave as described here.
With `owner`, files and directories show as owned by that existing account
instead of `selfhosted-s3` (the group and modes stay), for an app that must
own its files: the kernel lets only a file's owner set its modification time,
so `group: selfhosted-s3` alone isn't enough for Immich, which sets it after
moving an upload into its library. Create the account before the mount (the
`immich` playbook does).
The credentials are rclone `RCLONE_CONFIG_S3_*` variables in the unit's
root-only env file; there is no `rclone.conf`. The bucket must exist already,
since the remote doesn't try to create it (bucket-scoped R2 tokens can't).

The directory under each mount belongs to `selfhosted-s3` with mode 0700
(`fusermount3` needs the mounting user to own it), so nothing lands on the
local disk while the bucket isn't mounted. Stopping a unit unmounts it,
waiting up to 5 minutes for uploads; what's left in the cache uploads on the
next start. If rclone crashes, the unit's `ExecStopPost=` clears the dead mount
at once (the unit restarts after 5 seconds). Restarting a unit, or a crash,
also restarts the containers that use its mount through `container_host_mounts`
(the `container` role puts a drop-in on the unit; see Container below): they
would otherwise keep the dead mount. Each stop of the unit waits for those
containers to stop, and its start starts them again.

The `verification` entry point checks that each unit is active and mounted,
and lists the remote (`rclone lsf --max-depth 1` of its bucket and prefix) as
the unit's user with the unit's env file: a key that may not read the bucket
(e.g. a token scoped to another bucket) still mounts it, and then every access
fails with 403. The units have no systemd sandboxing: a private mount namespace
would hide the mount from the host, and `NoNewPrivileges=` breaks the setuid
`fusermount3`. Where an AppArmor profile confines `fusermount3` to a few
directories (Ubuntu 26.04), the role allows `/srv/s3/*` in
`/etc/apparmor.d/local/fusermount3` and reloads the profile.

Every mount's unit runs in `selfhosted.slice` (`Slice=`), a slice of its own
next to `system.slice` and `user.slice`; an existing unit moves there on the
next run, which restarts it once. `s3_mount_slice_resources` (same keys as
the containers', see Resource limits) limits all mounts together, as the
drop-in `/etc/systemd/system/selfhosted.slice.d/50-s3-mount-resources.conf`,
applied without restarting the mounts.

### Immich

```yaml
- name: Immich with its originals on R2
  hosts: photos
  gather_facts: false
  become: true
  vars:
    immich_enable: true
    immich_db_password: "{{ vault_immich_db_password }}"   # required, 16+ letters and digits
    # immich_port: 2283                     # default, published on 127.0.0.1 only
    # immich_ml_enable: true                # default; smart search, faces, OCR (1-2 GB of memory)
    # immich_thumbs_location: /var/lib/selfhosted/immich/data/thumbs   # keep thumbnails local
    # immich_checksum_check: false          # true: a monthly checksum run over the originals
    # immich_config:                        # deep-merged over the role's defaults
    #   newVersionCheck: {enabled: false}
    # immich_external_mounts:               # external libraries, read-only by default (see below)
    #   - {host: /srv/s3/photo-archive, path: /external/archive, group: selfhosted-s3}
    # immich_server_env: {TZ: Europe/Berlin}   # also immich_ml_env, immich_postgres_env, immich_redis_env
    s3_mount_enable: true
    s3_mount_buckets:                       # one mount per folder; owner: Immich's account
      - &immich_r2
        name: immich-library                # /srv/s3/immich-library, the default immich_library_location
        bucket: photos
        prefix: library
        owner: selfhosted-immich
        umask: "007"                        # no other local account reads the photos or database dumps
        provider: Cloudflare
        endpoint: https://<account id>.r2.cloudflarestorage.com
        access_key_id: "{{ vault_r2_access_key_id }}"
        secret_access_key: "{{ vault_r2_secret_access_key }}"
        cache_max_size: 2G
        rclone_args: {dir_cache_time: 168h, vfs_fast_fingerprint: true, s3_chunk_size: 64M}
      - {<<: *immich_r2, name: immich-thumbs, prefix: thumbs, cache_max_size: 1500M}
      - {<<: *immich_r2, name: immich-encoded-video, prefix: encoded-video, cache_max_size: 256M}
      - {<<: *immich_r2, name: immich-backups, bucket: photos-backups, prefix: "", cache_max_size: 256M}
  tasks:
    - name: Create Immich's account, which owns the files in its mounts
      ansible.builtin.include_role:
        name: afmigoo.selfhosted.immich
        tasks_from: user
    - name: Mount the buckets
      ansible.builtin.include_role:
        name: afmigoo.selfhosted.s3_mount
    - name: Run Immich
      ansible.builtin.include_role:
        name: afmigoo.selfhosted.immich
```

The `immich` playbook runs the same three steps. Immich (`v3.4.2`) runs as
four containers of the one account `selfhosted-immich` (home
`/var/lib/selfhosted/immich`) on a private podman network (`immich`, subnet
`immich_network_subnet`): `immich-server`, `immich-ml`, `immich-postgres` and
`immich-redis` (Valkey, no password, reachable only from the network). Only
the server publishes a port, `127.0.0.1:2283`; put `caddy` in front of it
(`upstream: 127.0.0.1:2283`). Rootless podman hands connections to that port
in from inside the network, so `IMMICH_TRUSTED_PROXIES` is the network's
subnet. The server's unit requires the database's and Valkey's, so it starts
after them and restarts with them. Server and machine learning are pinned to
`immich_version`; Postgres and Valkey to the digests of that release's
`docker-compose.yml`, so bump all of them together. The database password goes
to the containers in 0600 env files; Postgres takes it only when it creates
the database.

Each of Immich's folders lives where its `immich_<folder>_location` says and
is mounted at `/data/<folder>`: `<immich_data_dir>/<folder>` stays inside the
local data dir, a path under `/srv/s3` must be an `s3_mount` mount (the run
fails, and the server waits, while it isn't mounted; restarting the mount
restarts the server), and any other path is a local directory the role creates. rclone 1.60 can't keep empty directories on
S3, so each S3 folder is a mount of its own (a bucket, or a `prefix` of one)
rather than local folders on top of one bucket. The defaults:

| Folder | Default | Why |
|--------|---------|-----|
| `library` | S3 (`/srv/s3/immich-library`) | the originals; the storage template moves uploads here, one PUT each |
| `thumbs` | S3 (`/srv/s3/immich-thumbs`) | thumbnails and previews, 10-20 % of the library |
| `encoded-video` | S3 (`/srv/s3/immich-encoded-video`) | transcoded videos |
| `backups` | S3 (`/srv/s3/immich-backups`, may be another bucket) | the nightly database dumps (14 kept), the one thing that can't be rebuilt |
| `upload` | local | the landing buffer: metadata is read from local disk, aborted uploads never reach S3 |
| `profile` | local | profile pictures |

The S3 entries need `owner: selfhosted-immich`: after copying an upload into
the library, Immich sets the file's modification time, which the kernel
allows only the file's owner (the group `selfhosted-s3` isn't enough). The
role fails while an S3 folder isn't owned by it (in check mode it only checks
that the folders are mounted). Give them `umask: "007"` too: with the default
`"002"` every local account on the host can read the originals and the
database dumps (account emails, password hashes, OAuth and SMTP settings),
which the local data dir (0750) and Postgres dir (0700) keep private.
Uploads are on local disk until the storage template's move succeeds; if a
move fails, the file stays in `upload/` until the job runs again, so back
`upload/` up too or check now and then that it holds only `.immich`.

Local disk, for a budget of about 10 GB:

| What | Where | Size |
|------|-------|------|
| Postgres | `immich_postgres_dir` | 1-3 GB, growing with the library |
| Model cache | `immich_ml_cache_dir` | about 1 GB with the default models |
| rclone VFS caches | `/var/cache/selfhosted-s3/<name>` | the sum of `cache_max_size`, e.g. 2G + 1500M + 256M + 256M = 4 GB, plus whatever isn't uploaded yet |
| `upload/`, `profile/` | `immich_data_dir` | uploads in flight, profile pictures |
| Container images | the account's podman storage | about 4 GB more, not Immich data |

`cache_max_size` is soft: files not uploaded yet stay in the cache. During a
first bulk import, or while R2 is down or refuses the token, the library
cache grows by the whole backlog, and once Immich has removed an upload from
`upload/` that cache holds the only copy until rclone has uploaded it. Leave
headroom for the largest import batch (a full disk also stops Postgres on the
same filesystem), and never delete `/var/cache/selfhosted-s3/<name>`, or set
its entry `state: absent`, while uploads are pending.

With thumbnails on S3, every timeline view reads them from the thumbs mount's
cache, and from R2 (one Class B GET each, cached afterwards) once they've
dropped out of it: past `cache_max_size`, or after `vfs_cache_max_age` (24
hours by default; raise it on the thumbs entry, e.g. `vfs_cache_max_age:
720h`, to keep them longer within the size cap). Set
`immich_thumbs_location: /var/lib/selfhosted/immich/data/thumbs` to keep them
local instead, at 10-20 % of the library's size. Machine learning reads the
previews, never the originals. Videos in accepted codecs stream the original
from the library mount; `immich_config: {ffmpeg: {transcode: all}}` keeps a
transcoded copy of each in `encoded-video` instead. A library cache smaller
than an upload batch means thumbnail generation downloads some originals
again (Class B, free egress on R2).

Recommended `s3_mount` settings for Immich's mounts, as above:
`dir_cache_time: 168h` (R2 has no change notifications, so rclone otherwise
lists a directory again every minute something looks at it), `vfs_fast_fingerprint:
true` (no HEAD request to open a cached file), `s3_chunk_size: 64M` (a 1 GB
video in 16 multipart parts, Class A operations, instead of 200) and a
`cache_max_size` cap per mount. Leave `no_modtime` and `use_server_modtime`
unset: Immich reads modification times as the date of photos without EXIF
dates. The long directory cache assumes Immich is the only writer: anything
written to those prefixes behind the mount's back shows up only after a week
or a restart of the mount.

The system config is rendered to `/var/lib/selfhosted/immich/config/immich.json`
(`IMMICH_CONFIG_FILE`) from the role's defaults with `immich_config`
deep-merged over them; a change restarts the server, and Immich's settings
page becomes read-only. The defaults turn off the three integrity checks (each
night they list every folder, stat every original, or read originals for an
hour, all on S3), the external library scan and file watching; they turn on
the storage template, the nightly tasks, the daily database dump and machine
learning (smart search, faces and OCR, reading the previews). With the
integrity checks off nothing reports damaged originals, which is left to the
bucket's durability; `immich_checksum_check: true` runs the checksum check on
the 1st of each month (up to an hour). Every other setting keeps Immich's
default; see Immich's config file docs for the keys.

Each container's environment is the role's with `immich_server_env`,
`immich_ml_env`, `immich_postgres_env` or `immich_redis_env` combined over it
(your keys win); a change restarts that container. Machine learning listens on
`IMMICH_HOST=0.0.0.0`: Immich's default `[::]` makes it crash-loop ("Address
family not supported") on a kernel without IPv6, as `afmigoo.provision.harden`
leaves it, and the private network has only IPv4 anyway.

`immich_external_mounts` adds external libraries: each entry is a host mount
of the server container as the `container` role's `container_host_mounts`
takes it (`host`, `path`, `group`, `require_mountpoint`, `unit`), read-only
unless it sets `read_only: false`. `path` must be outside `/data`, `/config`
and `/usr/src`, e.g. `/external/archive`. For a bucket, mount it with
`s3_mount` (`read_only: true` there too) and give the entry
`group: selfhosted-s3`; the account joins the entries' groups before any
container starts, and a restart of the mount restarts the server, as for the
S3 folders. Then add the path (`/external/archive`) as an External Library in
Immich's administration (External Libraries, import paths). The role keeps
the scheduled library scan off: each scan lists every folder of the library,
one LIST request per folder on S3, so scan by hand (Scan on the library) after
adding files.

Immich needs 6 GB of memory with machine learning (`immich_ml_enable`), 4 GB
without; turning it off later leaves the machine learning container running
until you stop it. Manage the containers as the account:

```sh
sudo -u selfhosted-immich XDG_RUNTIME_DIR=/run/user/$(id -u selfhosted-immich) systemctl --user status immich-server
sudo -u selfhosted-immich XDG_RUNTIME_DIR=/run/user/$(id -u selfhosted-immich) journalctl --user -u immich-server -f
```

### Caddy

```yaml
- name: Caddy
  hosts: storage
  gather_facts: false
  become: true
  vars:
    caddy_enable: true
    caddy_acme_email: admin@example.com     # required
    # caddy_https_port: 443                 # default; e.g. 8443
    caddy_sites:
      - address: files.example.com          # or several, comma-separated; may carry a port
        upstream: 127.0.0.1:8080            # TCP on 127.0.0.1 only
        # extra: ["encode zstd gzip"]       # raw directives in the site block
    # caddy_global_extra: []                # raw lines in the global options block
    # DNS-01 instead of HTTP-01/TLS-ALPN-01, e.g. for names pointing into a VPN:
    # caddy_acme_dns:
    #   module: github.com/caddy-dns/cloudflare
    #   provider: cloudflare {env.CLOUDFLARE_API_TOKEN}
    # caddy_acme_dns_resolvers: [1.1.1.1]  # for split-horizon DNS
    # caddy_secret_env:
    #   CLOUDFLARE_API_TOKEN: "{{ vault_cloudflare_token }}"
  roles:
    - role: afmigoo.selfhosted.caddy
```

Caddy (`docker.io/library/caddy:2.11.9`) runs rootless as
`selfhosted-caddy` with `Network=host`, so it binds the host's ports itself:
HTTP on 80 (ACME HTTP challenges, redirects to HTTPS) and HTTPS on
`caddy_https_port`, plus any port a site address names. The role writes
`caddy_https_port` into every HTTPS address that has no port of its own
(`files.example.com` becomes `files.example.com:8443`) instead of setting
Caddy's `https_port` option, because Caddy keeps a port in its HTTP-to-HTTPS
redirects only when the address names it; with 443 the redirect has no port.
Certificates and state live in `/var/lib/selfhosted/caddy/data` and `config`;
the Caddyfile is rendered to `/var/lib/selfhosted/caddy/etc/Caddyfile`. A new
Caddyfile is checked with `caddy validate` (in a throwaway container of the
same image) before it replaces the old one, so a bad change never reaches the
running Caddy, and a changed one is applied with `caddy reload`, without a
restart. The admin API listens on a unix socket in `config` instead of
`localhost:2019`, so only the service account can reach it.

By default Caddy gets certificates with HTTP-01 and TLS-ALPN-01 challenges, so
the CA must reach the site's name on ports 80 or 443. For names it can't reach,
such as records that point into a VPN, set `caddy_acme_dns`: the role then
builds `caddy_image` with that caddy-dns module on the host (`xcaddy` in
`caddy_builder_image`, as the service account; it takes a few minutes and about
1 GiB of memory, and is redone only when the Containerfile changes) and renders
`acme_dns <provider>`, so every site uses DNS-01. Secrets such as the API token
go in `caddy_secret_env` and the provider line names them as `{env.NAME}`; the
container gets them from a 0600 env file, and so does `caddy validate`, since
providers refuse an empty token. Caddy checks the TXT record has appeared
before it asks the CA; where the host's resolver serves its own copy of the
zone (split-horizon DNS) it never will, so name public resolvers in
`caddy_acme_dns_resolvers`. Caddy still needs outbound access to the CA and the
provider's API.

The role never changes the host's network settings; it fails before touching
anything unless:

- `net.ipv4.ip_unprivileged_port_start` is at or below the lowest port Caddy
  binds (80), since a rootless process on the host network can't bind below
  it. With `afmigoo.provision.harden`:
  `harden_os_sysctl_overwrite: {net.ipv4.ip_unprivileged_port_start: 80}`.
- ufw, when active, allows each of those ports over TCP (one-port, list and
  range rules count), e.g. `harden_ufw_allowed_ports: [{port: 80}, {port: 443}]`.
  HTTP/3 also wants the HTTPS port over UDP, which the role doesn't check.

### Resource limits

Limits are systemd cgroup settings at three levels, each a cgroup further up
the tree. A busy app can use the whole host while the others idle, and when
several are busy at once, the levels decide who gets what:

| Level | systemd unit | Variables |
|-------|--------------|-----------|
| One container | the container's unit in its user's systemd | `container_resources`, per app e.g. `immich_server_resources` |
| One app (all containers of its service user) | drop-in on `user-<uid>.slice` | `container_user_resources`, per app `<app>_user_resources` |
| The S3 mounts (system units) | drop-in on `selfhosted.slice` | `s3_mount_slice_resources` |
| Host-wide | drop-ins on `system.slice` and `user.slice` | `podman_system_slice_resources` and `podman_user_slice_resources` in `afmigoo.provision.podman` |

All of them take the same keys, also in `afmigoo.provision.podman`, and all
are empty by default (no limits):

```yaml
immich_server_resources:
  memory_low: 256M      # MemoryLow=: bytes with K/M/G/T, 0-100% of RAM or infinity
  memory_high: 1536M    # MemoryHigh=: throttled and reclaimed above this
  memory_max: 2G        # MemoryMax=: OOM-killed inside the cgroup above it
  cpu_weight: 100       # CPUWeight=: 1-10000, systemd's default is 100
  # cpu_quota: 200%     # CPUQuota=: a cap even on an idle host (100% is one CPU)
  # tasks_max: 4096     # TasksMax=: a number, 0-100% or infinity
```

| App | Containers | Its user's slice |
|-----|-----------|------------------|
| `immich` | `immich_server_resources`, `immich_ml_resources`, `immich_postgres_resources`, `immich_redis_resources` | `immich_user_resources` |
| `caddy` | `caddy_resources` | `caddy_user_resources` |
| `minecraft` | `minecraft_resources` (`memory_high` and `memory_max` above `minecraft_memory`, the JVM needs more than its heap) | `minecraft_user_resources` |

- The container level goes into the unit's `[Service]` section. Quadlet runs
  podman with `--cgroups=split`: conmon stays in the unit's cgroup and the
  container gets one below it, so the unit's limits bind the container. A
  change restarts the container. These are not podman's `--memory`/`--cpus`;
  don't add those through `container_extra` as well.
- The app level is a root-owned drop-in,
  `/etc/systemd/system/user-<uid>.slice.d/50-selfhosted-resources.conf`, so
  the service user can't lift it. It covers the user's systemd and everything
  in it. A change applies without a restart; empty removes it. A
  `daemon-reload` alone only updates systemd's view of an active slice, not
  its cgroup (systemd 257): systemd writes the files when a unit starts in the
  slice, so the role starts a no-op `systemd-run` unit there. All containers
  of one user share the slice, so every `container` call for that user must
  pass the same `container_user_resources`: the role fails when a call in the
  same run passes other values. The app roles pass their
  `<app>_user_resources` to each of their containers.
- `s3_mount`'s rclone units are system units and run in `selfhosted.slice`, a
  sibling of `system.slice` and `user.slice`, so they neither eat into
  `system.slice`'s protection nor share `user.slice`'s cap.
- The container and app levels need the `memory`, `cpu` and `pids`
  controllers in the user's systemd. systemd delegates them to
  `user@<uid>.service` by default, and the verification checks it. The io
  controller isn't delegated, so there are no IO limits.
- The `verification` entry points compare the values with what systemd
  applied (the numbers behind `systemctl show`) and check that each
  container runs inside its unit's cgroup. Pass them the same variables.

Suggested values (not defaults) for a server that idles most of the time and
runs one busy app at a time, where system services must not be throttled and
nothing outside the containers may be OOM-killed:

- No `cpu_quota` anywhere: a quota caps even an idle host, while weights only
  act when CPUs are contended, so a busy app still gets every core.
  `cpu_weight` on an app's slice (or a container) sets its share when
  several apps are busy.
- Per app, `memory_high` a little below `memory_max` (e.g. 1.5G and 2G): the
  app is throttled and reclaimed before anything is killed, which matters most
  without swap. Above `memory_max` the kernel OOM-kills a process inside that
  app, not elsewhere. The unit keeps running (Quadlet units have
  `OOMPolicy=continue`); if the container's main process was the one killed,
  `Restart=always` restarts the container.
- `memory_low` only protects as much as every cgroup above it does: cgroup v2
  caps a child's protection at its parent's. An app's `memory_low` does
  nothing unless `user.slice` has a `memory_low` at least as large as the sum
  of the apps' own (`podman_user_slice_resources`), and a container's
  `memory_low` only shares out its app's.
- The host-wide level comes from `afmigoo.provision.podman`: `memory_low`
  and `cpu_weight` for `system.slice`, a `memory_max`/`memory_high` cap for
  `user.slice` (RAM minus about 1 to 1.5G) so an OOM stays among the
  containers. Leave room in that cap for `selfhosted.slice` (`rclone` needs
  little memory: its cache is on disk).

### Container (for app roles)

`container` does nothing alone. An app role includes it once per container,
with its inputs as `vars:` and `apply: tags:` so the app's tags reach it:

```yaml
- name: Run the app container
  ansible.builtin.include_role:
    name: afmigoo.selfhosted.container
    apply:
      tags: [myapp]
  vars:
    container_enable: true
    container_name: myapp                       # container and unit name
    # container_user: selfhosted-myapp           # default; home container_base_dir/myapp
    # container_base_dir: /var/lib/selfhosted    # default
    container_image: docker.io/library/nginx:1.29
    # or build on the host instead (tagged localhost/myapp:latest):
    # container_build:
    #   containerfile: "{{ _myapp_containerfile }}"   # rendered in the app role
    #   files: {entrypoint.sh: "..."}                 # extra build context files
    container_ports: ["8080:80/tcp"]
    container_bind: 127.0.0.1                   # default 0.0.0.0
    container_volumes: ["/var/lib/selfhosted/myapp/data:/data"]
    container_host_mounts:                      # mountpoints of their own, e.g. an S3 bucket
      - host: /srv/s3/photos
        path: /photos
        read_only: false                        # default true
        group: selfhosted-s3                    # optional: host group the container keeps
        # require_mountpoint: true              # default
        # unit: selfhosted-s3-photos.service    # default for /srv/s3/<name>: the system unit that provides it
    container_env: {TZ: UTC}
    container_secret_env: {API_TOKEN: "{{ vault_myapp_token }}"}   # 0600 EnvironmentFile
    container_extra: ["PodmanArgs=--stop-timeout=30"]              # raw [Container] lines
    # container_unit_extra: []                  # raw [Unit] lines, e.g. ordering (see below)
    # container_service_extra: []               # raw [Service] lines, after (and overriding) the role's
    # container_network: ""                     # private Quadlet network shared by the user's containers
    # container_network_extra: []               # raw [Network] lines, e.g. [Subnet=10.89.0.0/24]
    # container_resources: {}                  # this container's limits (see Resource limits)
    # container_user_resources: {}             # all of container_user's containers; same in every call
    container_restart: "{{ __myapp_config is changed }}"           # restart for the app's own config files
  tags: [myapp]
```

The service account is `container_user` (default `selfhosted-<name>`), home
`container_base_dir/<name>` (default `/var/lib/selfhosted/<name>`); the
container and unit keep the plain `container_name`. If that account already
exists with a different home (e.g. a package's own `myapp` user), the role
fails instead of touching it — pick another `container_user` or
`container_name`. The unit lands in
`<home>/.config/containers/systemd/<name>.container`. A changed unit, image or
secret env file restarts the service. When the app role has to write files the
user owns before the container first starts, it creates the user first with
`tasks_from: user` (as `minecraft` does).

Several containers can share one service account, and with it one rootless
podman, its networks and its systemd: pass the same `container_user` and
`container_home` in each call. They can then join a private network
(`container_network`): the role writes the Quadlet unit
`<home>/.config/containers/systemd/<network>.network` (podman network
`<network>`, `container_network_extra` adds raw `[Network]` lines) and adds
`Network=<network>.network`, so each container's unit requires the network's
and the containers reach each other by `container_name`. `container_unit_extra`
orders them (`Requires=` and `After=` on another container's `<name>.service`),
and `container_service_extra` adds or overrides `[Service]` settings such as
`TimeoutStartSec=`. This needs no pods, so it works on podman 4.4+ (Ubuntu
24.04 has 4.9). Every container on a network must pass the same
`container_network_extra`; podman creates the network once, so a change needs
`podman network rm` with its containers stopped. With a network the role
creates `/var/lib/cni` if it's missing: podman 4 otherwise hides all of
`/var/lib` from a rootless network, and with it the account's network
configs, so the containers fail with "network not found". The account's comment is
taken from its home's name, and a build context is `~/build-<name>` when the
home isn't named after the container.

One `include_role` per container, not a loop: the handlers of a looped
`include_role` see only the last item's variables, so they would restart the
wrong container.

```yaml
- name: Run the app's database
  ansible.builtin.include_role:
    name: afmigoo.selfhosted.container
  vars: &myapp
    container_enable: true
    container_name: myapp-db
    container_user: selfhosted-myapp
    container_home: /var/lib/selfhosted/myapp
    container_image: docker.io/library/postgres:17
    container_network: myapp

- name: Run the app's web server, which reaches the database as myapp-db
  ansible.builtin.include_role:
    name: afmigoo.selfhosted.container
  vars:
    <<: *myapp
    container_name: myapp-web
    container_image: docker.io/library/nginx:1.29
    container_unit_extra: [Requires=myapp-db.service, After=myapp-db.service]
```

`container_host_mounts` is for host directories that are mountpoints of their
own, such as a FUSE mount. Each one becomes `Volume=<host>:<path>:rslave`
(plus `,ro` unless `read_only: false`), so a mount that comes up or comes back
after the container started still reaches it, and the host path needn't
belong to the service user. With `group`, the service user joins that existing
group (its user systemd restarts when that changes, so the container gets it)
and the container keeps it through `--group-add keep-groups`. With
`require_mountpoint` (the default), the run fails while the host path isn't
mounted, and the unit's `ExecStartPre=/usr/bin/mountpoint -q <host>` keeps the
container off the empty directory underneath: it retries every 10 seconds,
with no start limit, until the mount is up (user units can't order themselves
after the system's mount units).

A running container keeps its own copy of a FUSE mount: when the mount's unit
restarts or crashes, the container goes on seeing the dead mount ("Transport
endpoint is not connected") even after the mount is back. So the system unit
that provides a host mount (`unit`) stops the container whenever it stops,
also after a crash, and starts it again once it's up: the role writes a
root-owned drop-in
`/etc/systemd/system/<unit>.d/50-<container_user>.<container_name>.conf` with
`ExecStopPost=` (a blocking `systemctl --user -M <user>@ stop`) and
`ExecStartPost=` (a non-blocking start) lines, and reloads systemd without
restarting the unit. Each stop of the unit therefore waits for its containers
to stop. `unit` defaults to `selfhosted-s3-<name>.service` for a host path
`/srv/s3/<name>` (an `s3_mount` mount) and to none for any other path; `""`
turns it off. When a mount goes from the list or names another unit, the next
run removes the container's drop-in from the old unit. `require_mountpoint`
still keeps the container off the empty directory (at boot, too): the start
from the drop-in only saves waiting for the next retry. The role can't tell
when a container is gone for good, so remove its drop-ins yourself then.

### Systemd service (for host services)

`systemd_service` is the host-side counterpart of `container`, for services
that have to run outside a container (e.g. a FUSE mount). A role includes it
once per unit:

```yaml
- name: Run the host service
  ansible.builtin.include_role:
    name: afmigoo.selfhosted.systemd_service
    apply:
      tags: [myservice]
  vars:
    systemd_service_enable: true
    systemd_service_name: myservice                    # unit /etc/systemd/system/myservice.service
    # systemd_service_user: selfhosted-myservice        # default, with a group of the same name
    # systemd_service_home: /var/lib/selfhosted/myservice   # default
    systemd_service_unit: [After=network-online.target, Wants=network-online.target]
    systemd_service_service:                            # after User=, Group=, Restart=on-failure, RestartSec=5
      - Type=notify
      - ExecStart=/usr/bin/myservice --listen 127.0.0.1:9000
    systemd_service_secret_env: {API_TOKEN: "{{ vault_myservice_token }}"}   # /etc/selfhosted/myservice.env, 0600
    # systemd_service_state: absent                     # stop, disable, remove the unit and env file
  tags: [myservice]
```

The lines are written as given, so `%` and `$` in `Exec` lines need doubling
(`%%`, `$$`) to reach the command literally; a later single-value setting
overrides the role's default. systemd reads the env file as root before it
drops to `User=`, so the service user can't read it. A changed unit or env
file restarts the service. `absent` keeps the user and its home, since other
units may share them (they must then also share `systemd_service_home`).

## Development

```sh
python3 -m venv .venv && . .venv/bin/activate   # or a pyenv env named as in .python-version
make install    # pip packages and collections
make lint       # ansible-lint (production profile)
make syntax     # syntax-check every Molecule scenario
make build      # collection tarball
```

`make` lists every target.

### Molecule tests

`extensions/molecule/` has one scenario per role (`container`, `systemd_service`, `s3_mount`, `immich`,
`caddy`, `minecraft`), plus
`minecraft-fabric` for the Fabric backend. Each runs its role alone with the
role's test vars: `roles/<role>/vars/test.yml` (`import_role` with
`vars_from: test`), or `test-<scenario>.yml` for a scenario of its own (the role
never loads these files itself). A scenario's `prepare.yml` installs podman,
which the roles expect. Each boots its VMs with vagrant-libvirt (Debian 13,
Ubuntu 24.04 and 26.04 unless noted), runs prepare, converge, idempotence, then
the role's `verification` entry point on all of them at once, and destroys them.

- `container` runs a pulled busybox httpd (1 vCPU each, 1 GiB for Debian, 2 GiB
  for Ubuntu: 3 vCPU, 5 GiB). It also checks the foreign-account guard: `prepare.yml`
  creates a plain user whose name collides with a default `container_user`, and
  `verify.yml` asserts the role refuses to touch it. For `container_host_mounts`,
  `prepare.yml` mounts a tmpfs only one group may read, and `verify.yml` checks
  the container reads it through that group, can't write to it, sees a mount made
  under it later (rslave), doesn't start while it's unmounted and starts by
  itself once it's back, and that the run fails on a host path that isn't mounted.
  A oneshot unit stands in for the mount's unit (`unit`): restarting it restarts
  the container, and the drop-in goes when the mount no longer names the unit.
  Two more busybox containers share one account and a private network: one
  fetches from the other by name, and its unit is ordered after it.
  The test vars set small `container_resources` and `container_user_resources`:
  `verify.yml` reads them from the cgroup files, has an allocation above
  `memory_max` OOM-killed in the container, checks that a call passing other
  user resources for the same account fails, and that empty ones remove the
  slice's drop-in and its limit.
- `systemd_service` runs a shell loop as a system unit (shared platforms, as
  `container`). Before converge it runs converge in check mode on the fresh
  hosts. `verify.yml` also checks that the service gets its secrets literally,
  restarts when they change, the env file goes when they're empty, the
  foreign-account guard, and `state: absent`.
- `s3_mount` mounts two paths of a bucket (one read-only, under a prefix) from
  a Garage server (`dxflrs/garage:v2.1.0`) that `prepare.yml` runs in rootful
  podman on each VM, with the bucket and key from the role's test vars
  (shared platforms). Before converge it runs converge in check mode on the
  fresh hosts. `verify.yml` moves files both ways between Garage and the mount,
  checks that the mount group may write and others only read (nothing with
  `umask: "007"`), that `owner` replaces the files' owner, that the
  read-only mount refuses even root, that nobody else can write to the
  directory under a stopped mount, that killing rclone clears the dead mount
  even when the unit doesn't restart, `state: absent` (with a stale `owner`),
  that an owner that doesn't exist fails the run before a unit is written,
  that the verification fails on a mount whose key may not read the bucket,
  that the units run in `selfhosted.slice` with the test vars'
  `s3_mount_slice_resources` in its cgroup files, and that a unit from before
  `Slice=` moves there on the next run.
- `immich` runs Immich with machine learning but smart search, faces and OCR
  off, so no model is downloaded (2 vCPU and 3 GiB each: 6 vCPU, 9 GiB;
  `SERIAL=1` on a smaller host), on hosts that `prepare.yml` first reboots with
  IPv6 off (`ipv6.disable=1`, as `afmigoo.provision.harden` does). `prepare.yml`
  then runs the `s3_mount` scenario's `prepare.yml` (the Garage server), adds a second bucket, creates
  Immich's account and mounts library, thumbs and encoded-video (prefixes of
  one bucket) and backups (the other bucket) with the recommended rclone
  settings, owned by that account with `umask: "007"`. Before converge it runs converge in check
  mode. `verify.yml` signs up an admin, checks the rendered system config,
  uploads a photo through the API and finds it moved into the library mount
  with its modification time and in Garage, its thumbnails in the thumbs
  mount, a database dump in the backups bucket, that one account runs the
  containers with the server's unit ordered after the database's, that
  machine learning answers the server and never restarted, the environment
  override, an external library read-only, that a changed config restarts
  only the server, that restarting the library mount restarts the server,
  which then reads the original again, and the port on 127.0.0.1 only.
- `caddy` builds the image with the Cloudflare DNS module (1 vCPU and 2 GiB
  each: 3 vCPU, 6 GiB) and serves three sites (two on explicit ports, one of them 443) with certificates from
  Caddy's internal CA (`local_certs`, since ACME can't reach the VMs) in front
  of a busybox httpd that `prepare.yml` runs on 127.0.0.1; `prepare.yml` also
  lowers `net.ipv4.ip_unprivileged_port_start` to 80 and installs ufw, inactive
  (shared platforms). Before converge it runs converge in check mode on the
  fresh hosts. `verify.yml` checks the redirects on 80 keep the HTTPS port (8443)
  and leave out 443, every site over HTTPS,
  that a changed Caddyfile is reloaded without a restart and an invalid one
  never installed, that `caddy validate` and the running Caddy get the DNS
  provider's token, and that the role refuses the host while the sysctl is too
  high or an active ufw blocks its ports, and accepts list and range rules.
- `minecraft` builds the server image and starts it with a 1 GiB heap
  (2 vCPU and 3 GiB each: 6 vCPU, 9 GiB) with the Paper backend. Its first
  start downloads and patches the server, so the run takes a while.
- `minecraft-fabric` does the same with the Fabric backend and two mods
  (`vars/test-fabric.yml`), on Debian 13 only (2 vCPU, 3 GiB).
- `playbook-minecraft_from_scratch` tests the `minecraft_from_scratch` playbook with the roles
  it pulls in from `afmigoo.provision`: no `prepare.yml`, so the playbook sets up
  and hardens bare hosts and installs podman, then the verify playbooks of both collections check
  every role it ran. Playbook scenarios are named `playbook-<playbook>`:
  `converge.yml` and `verify.yml` start with a play that loads each role's
  `vars/test.yml` with `include_vars`, and set what the dependency roles need
  as `vars:` on their `import_playbook`. 2 vCPU and 3 GiB each, like `minecraft`.

```sh
make test-minecraft           # one scenario (molecule test -s minecraft)
make test                     # all of them, one scenario at a time (molecule test --all)
make test-minecraft SERIAL=1  # one platform at a time, only one VM up (molecule test -p ...)
make destroy                  # clean up after an interrupted run
```

On a host that can't fit a scenario's VMs at once (`minecraft` needs 9 GiB),
add `SERIAL=1`: each platform runs the whole sequence on its own, so the run
needs one VM's memory but takes about three times as long. Don't pass
`--workers` above 1 on a small host. The passwords and keys in
`roles/*/vars/test.yml` are throwaways, allowlisted for gitleaks in
`.gitleaks.toml`.

Role conventions (variable prefixes, layout, check mode, tags, handlers) follow
the `ansible-roles` guide in afmigoo.provision (`docs/ansible-roles/SKILL.md`).
