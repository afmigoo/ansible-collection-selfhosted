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
| `afmigoo.selfhosted.systemd_slice` | Systemd slices with resource limits: a unit file `selfhosted-<name>.slice` per slice of its own (children of `selfhosted.slice`), a drop-in for slices systemd already has (`system.slice`, `user.slice`, `selfhosted.slice`); changed limits reach running slices without a restart. Containers and host services join one with `container_systemd_slice`, `systemd_service_slice`, `s3_mount_systemd_slice` or an app role's `<app>_systemd_slice` |
| `afmigoo.selfhosted.s3_mount` | Mounts S3 buckets (any S3-compatible backend, e.g. Cloudflare R2) on the host at `/srv/s3/<name>` with the distro's rclone and a full VFS cache, one systemd unit per bucket via `systemd_service`, for containers to use through `container_host_mounts` |
| `afmigoo.selfhosted.dufs` | dufs file server (web UI and WebDAV) on `127.0.0.1:8080` for a reverse proxy, run with `container`; one root per instance, such as an `s3_mount` bucket, accounts with SHA-512 crypt password hashes in a 0600 config file, upload on, delete, search and zip off by default |
| `afmigoo.selfhosted.immich` | Immich photo server: server, machine learning, Postgres and Valkey as four containers of one account on a private network, server on `127.0.0.1:2283` for a reverse proxy; media in `/srv/<name>`, any folder movable elsewhere; system config rendered from variables |
| `afmigoo.selfhosted.caddy` | Caddy as the host's only reverse proxy and TLS terminator (automatic HTTPS), rootless on the host network via `container`: HTTP on 80, HTTPS on `caddy_https_port`, one site per `caddy_sites` entry proxying to 127.0.0.1; checks, never sets, the unprivileged port sysctl |
| `afmigoo.selfhosted.wireguard` | WireGuard VPN on the host (`wg-quick@wg0`, UDP 51820): its peers reach only the listed ports of the server's VPN address, where Caddy (or another service) binds, enforced by the role's own nftables table; the server key is generated or given, and the role prints each peer's client config |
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
    minecraft_port: 25565
    minecraft_properties:
      motd: My server
      max-players: 10
      difficulty: normal
    minecraft_enable_rcon: true
    minecraft_rcon_password: "{{ vault_minecraft_rcon_password }}"
    minecraft_resources: {MemoryMax: 4G}   # passed through to the container's container_resources
    # minecraft_systemd_slice: games        # run in selfhosted-games.slice (see Systemd slices)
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
        # group: selfhosted-myapp-ro    # files show as this group's (default selfhosted-s3); created if missing
        # umask: "007"                  # quoted; other users can't read (default "002": they may)
        # rclone_args:                  # rclone mount options over the role's defaults
        #   dir_cache_time: 5m          # --dir-cache-time=5m (default 1m)
        #   vfs_write_back: 30s         # --vfs-write-back=30s
        #   vfs_fast_fingerprint: true  # a bare flag
        #   vfs_cache_max_age: false    # drops a default (24h)
        # state: absent                 # remove the unit, env file and cache
    # s3_mount_systemd_slice: storage   # every mount's unit in selfhosted-storage.slice (see Systemd slices)
  roles:
    - role: afmigoo.selfhosted.s3_mount
```

The role installs the distro's `rclone` and `fuse3` and runs each mount as
the system account `selfhosted-s3` with `--vfs-cache-mode full` (cache in
`/var/cache/selfhosted-s3/<name>`, files dropped after 24 hours) and a
one-minute directory cache, so objects added behind its back show up within a
minute. `cache_max_size` is a soft cap: rclone never evicts files that are
open or not uploaded yet, so a large import, or the S3 side being down or
refusing the key, grows the cache by everything still waiting. Leave headroom
for the largest batch you write at once, and don't delete a cache (or set the
entry `state: absent`) while uploads are pending: until they're uploaded, the
cache holds the only copy. Files show as `selfhosted-s3`'s, in the group
`selfhosted-s3`, with mode 0664 (directories 0775, `umask: "002"`): the group
may write, and every local account may read. `umask: "007"` (0660 and 0770)
shuts out everyone but the owner and the group; use it for private data.

`group` puts an entry's files in a different group instead (rclone `--gid`);
unlike `owner`, the role creates the group itself if it doesn't exist yet,
the same way it already creates `selfhosted-s3`. This is the normal way to
share a mount: give a container the group with `container_host_mounts` and
`group: <name>` (see Container below), or add another service's own account
to it by hand (e.g. `afmigoo.selfhosted.immich`'s `immich_user_groups`).
`owner` is different: it makes files and directories show as owned by that
existing account instead of `selfhosted-s3` (`group` and the modes stay), for
an app that must own its files. The kernel lets only a file's owner set its
modification time explicitly (tested: a group member's `touch -d` on a
`--default-permissions` mount gets "Operation not permitted"; `touch`, which
sets the time to now, works for anyone with write access), so `group` alone
isn't enough for Immich, which sets the time after moving an upload into its
library; it needs `owner: selfhosted-immich` on that mount instead. Unlike
`group`, the `owner` account must already exist, or the role fails (in check
mode it only says so, since the same run may create it) — see Immich below
for the ordering this forces.

`rclone_args` tunes the rest of `rclone mount`: it is combined over the
role's defaults (`vfs_cache_max_age: 24h`, `dir_cache_time: 1m`), each key
rendered as `--key-with-dashes=value`, `true` as a bare flag, and `false` or
null leaving the option out. The flags the layout above depends on (cache
mode and dir, `--allow-other`, `--default-permissions`, uid, gid, umask
(set it with `umask`), `--read-only`, `--vfs-cache-max-size`) are rendered by the role; nothing
stops you from repeating one in `rclone_args`, where it wins, but the mount
may then no longer behave as described here.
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
would otherwise keep the dead mount. The units have no systemd sandboxing: a private mount namespace
would hide the mount from the host, and `NoNewPrivileges=` breaks the setuid
`fusermount3`. Where an AppArmor profile confines `fusermount3` to a few
directories (Ubuntu 26.04), the role allows `/srv/s3/*` in
`/etc/apparmor.d/local/fusermount3` and reloads the profile.

The units run in `system.slice`. `s3_mount_systemd_slice` puts all of them
in a slice from `systemd_slice` instead (`Slice=` in each unit, through
`systemd_service_slice`, so the same prefix applies). The role fails
before it changes anything while the slice has no unit file (in check mode
it only says so). Changing it restarts the mounts, and with them the
containers that use them.

### dufs

```yaml
- name: dufs on an S3 bucket
  hosts: storage
  gather_facts: false
  become: true
  vars:
    s3_mount_enable: true
    s3_mount_buckets: [...]                 # as above, e.g. files
    dufs_enable: true
    # dufs_listen_address: 127.0.0.1        # default; 0.0.0.0 publishes on all interfaces
    # dufs_port: 8080                       # default, published on dufs_listen_address only
    # dufs_serve_path: /srv/data            # default: the root dufs serves, in the container
    dufs_host_mounts:                       # required; passed to container_host_mounts
      - host: /srv/s3/files
        path: /srv/data
        read_only: false                    # default true
        group: selfhosted-s3
    dufs_users:                             # required
      - name: me
        password_hash: "{{ vault_dufs_me_hash }}"   # openssl passwd -6: "$6$..." (SHA-512 crypt) only
        read_write: true                    # default false: read-only
        # paths: ["/"]                      # default, relative to dufs_serve_path
      - name: family
        password_hash: "{{ vault_dufs_family_hash }}"
        paths: [/photos]
    # dufs_allow_upload: true               # default
    # dufs_allow_delete: false              # default; also needed to overwrite or move a file (not to append)
    # dufs_allow_search: false              # default; walks the whole tree per search
    # dufs_allow_archive: false             # default; zip downloads read every file
    # dufs_hidden: [".cache", "*.tmp"]      # names left out of listings
    # dufs_resources: {MemoryMax: 512M}     # systemd resource limits for the container (container_resources)
    # dufs_systemd_slice: media             # run in selfhosted-media.slice (see Systemd slices)
  roles:
    - role: afmigoo.selfhosted.s3_mount
    - role: afmigoo.selfhosted.dufs
```

dufs (`docker.io/sigoden/dufs:v0.47.0`, a web UI plus WebDAV) listens on
`dufs_listen_address:dufs_port` (`127.0.0.1:8080` by default) only; put a reverse proxy such as `caddy` in front of it. One
instance serves one root: for a second bucket with its own accounts, run the
role again with another `dufs_name` and `dufs_port`. The image has no `USER`,
so dufs runs as the container's root, which is `selfhosted-dufs` on the host;
`group: selfhosted-s3` lets it write to the bucket.

The accounts, flags and password hashes go into
`/var/lib/selfhosted/dufs/config/config.yaml` (0600), never on a command line,
and a changed file restarts the service. dufs takes only SHA-512 crypt hashes
(`$6$salt$hash` from `openssl passwd -6`, or `$6$rounds=N$salt$hash` from
`mkpasswd -m sha-512 -R N`), and the role refuses anything else. With hashed
passwords dufs falls back from Digest to Basic auth, so the password crosses
the wire with every request: serve it over TLS only. Without accounts dufs
would let everyone read and write, so `dufs_users` is required.

Uploading new files and folders is on. dufs needs `dufs_allow_delete` to
delete, and also to overwrite or move a file. It doesn't stop appending,
though: a `read_write` account can add bytes to the end of any existing file
(`PATCH` with `X-Update-Range: append`, dufs' resumable upload) and write
into an empty one, and dufs (v0.47.0) has no option against that. Grant
`read_write` only on paths where that is acceptable, or refuse `PATCH` in the
reverse proxy (which also stops resuming interrupted uploads). Search and zip downloads are off: dufs has no index
and walks the whole tree on every search or zip, which on a bucket costs a
LIST per folder each time, and a zip also downloads every file in it. Turn
them on for small trees only. Plain downloads and Range requests (seeking in
a video) read only the bytes asked for. Uploads are written straight to their
final name; on an `s3_mount` bucket the VFS cache holds the file until it is
closed, so an interrupted upload never reaches the bucket half-written.

On a fresh host, `afmigoo.selfhosted.dufs_from_scratch` runs base setup,
hardening and podman from `afmigoo.provision`, then `dufs`. Put
`dufs_host_mounts` and `dufs_users` in the inventory. dufs then listens on
127.0.0.1 only: run the `s3_mount` and `caddy` playbooks as well for a bucket
to serve and TLS in front of it.

#### Sharing a bucket with Immich

When dufs and Immich need nothing from each other, give each its own bucket
or prefix: dufs serves one mount, Immich keeps its folders on others, as in
their own sections. To let Immich show photos you keep in dufs (a phone
syncing its camera folder over WebDAV, say), mount the bucket once, serve it
read-write with dufs, and give Immich the same mount read-only as an external
library. Keep Immich's own folders, `library` especially, on local disk or
on a mount of their own: a folder Immich writes to must be owned by
`selfhosted-immich`, which takes a separate `s3_mount` entry with
`owner: selfhosted-immich` (see "Folders and external libraries on S3" above).

```yaml
- name: dufs and Immich sharing one bucket
  hosts: storage
  gather_facts: false
  become: true
  vars:
    s3_mount_enable: true
    s3_mount_buckets:
      - name: main                          # /srv/s3/main, shared by dufs and Immich
        bucket: main                        # no prefix: the whole bucket
        provider: Cloudflare
        endpoint: https://<account id>.r2.cloudflarestorage.com
        access_key_id: "{{ vault_r2_access_key_id }}"
        secret_access_key: "{{ vault_r2_secret_access_key }}"
        cache_max_size: 5G
    dufs_enable: true
    dufs_host_mounts:
      - {host: /srv/s3/main, path: /srv/data, read_only: false, group: selfhosted-s3}
    dufs_users: [...]
    immich_enable: true
    immich_db_password: "{{ vault_immich_db_password }}"
    immich_external_libraries:
      - {host: /srv/s3/main, path: /external/main}
    immich_config:
      library:
        watch: {enabled: true}              # index what dufs writes, within seconds
        scan: {enabled: true, cronExpression: "0 3 * * *"}   # nightly, for changes made around the mount
  roles:
    - role: afmigoo.selfhosted.s3_mount
    - role: afmigoo.selfhosted.dufs
    - role: afmigoo.selfhosted.immich
```

Then, in Immich's administration, add `/external/main` as one external
library with the exclusion patterns `**/Music/**` and `**/.obsidian/**` (or
whatever folders of yours hold images that aren't photos: album covers,
screenshots pasted into notes).

Immich must get the same mount as dufs (the same host path), not a second
`s3_mount` entry for the same bucket; the mount itself stays read-write for
dufs, and Immich's entry is read-only. With file watching on, Immich then
indexes a file written through dufs within about 6 seconds, new nested
folders included, because the write goes through the very mount it watches.
Files written to the bucket any other way (another rclone, the provider's web
console, a second mount) aren't noticed until a library scan, hence the
nightly scheduled scan. Watching and scanning cost the same: when the server
starts, and on each scan, Immich walks the whole library, one S3 LIST per
folder (not per file), cheaper when rclone's directory cache is still warm.
To see what that is for your bucket, count its folders (prints one number):

```sh
rclone lsf -R --dirs-only <remote>:<bucket> | wc -l
```

If dufs (and whatever syncs into it) should be the only way new photos reach
this library, keep Immich from accepting uploads of its own: set each user's
storage quota to 0 in Immich's administration (Users, edit; or `PUT
/api/admin/users/<id>` with `{"quotaSizeInBytes": 0}`); new users start
unlimited, so do it for every user you add. Uploads (`POST /api/assets`) then
fail with 400 "Quota has been exceeded!", while the external library's assets
don't count toward the quota and stay visible. Profile pictures (`POST
/api/users/profile-image`) ignore the quota; they go to local disk. Keep the
phone app's backup off. As a backstop that survives a reset of Immich's
database, refuse the upload endpoints in Caddy, in the Immich site's `extra`:

```yaml
caddy_sites:
  - address: photos.example.com
    upstream: 127.0.0.1:2283
    extra:
      - |-
        @upload {
            method POST PUT
            path /api/assets /api/assets/*/original /api/users/profile-image
        }
      - respond @upload 403
```

Browsing, thumbnails, downloads, search, albums and logging in are
unaffected.

### Immich

```yaml
- name: Immich
  hosts: photos
  gather_facts: false
  become: true
  vars:
    immich_enable: true
    immich_db_password: "{{ vault_immich_db_password }}"   # required, 16+ letters and digits
    # immich_listen_address: 127.0.0.1     # default; 0.0.0.0 publishes on all interfaces
    # immich_port: 2283                     # default, published on immich_listen_address only
    # immich_ml_enable: true                # default; smart search, faces, OCR (1-2 GB of memory)
    # immich_media_dir: /srv/immich         # default; mounted at /data
    # immich_library_dir: /mnt/disk/photos  # any folder elsewhere gets a mount of its own
    # immich_checksum_check: false          # true: a monthly checksum run over the originals
    # immich_config:                        # deep-merged over the role's defaults
    #   newVersionCheck: {enabled: false}
    # immich_external_libraries:            # read-only, added as External Libraries by hand
    #   - {host: /mnt/archive, path: /external/archive}
    # immich_user_groups: [selfhosted-s3]   # existing host groups selfhosted-immich also joins
    # immich_server_env: {TZ: Europe/Berlin}   # also immich_ml_env, immich_postgres_env, immich_redis_env
    # immich_server_resources: {MemoryMax: 2G}   # also immich_ml_resources, immich_db_resources, immich_redis_resources
    # immich_systemd_slice: media           # all four containers in selfhosted-media.slice (see Systemd slices)
  roles:
    - role: afmigoo.selfhosted.immich
```

Immich (`v3.4.2`) runs as four containers of the one account
`selfhosted-immich` (home `/var/lib/selfhosted/immich`) on a private podman
network (`immich`, subnet `immich_network_subnet`): `immich-server`,
`immich-ml`, `immich-postgres` and `immich-redis` (Valkey, no password,
reachable only from the network). Only the server publishes a port,
`immich_listen_address:immich_port` (`127.0.0.1:2283` by default); put `caddy`
in front of it (`upstream: 127.0.0.1:2283`). Rootless podman hands connections
to that port in from inside the network, so `IMMICH_TRUSTED_PROXIES` is the
network's subnet. The server's unit requires the database's and Valkey's, so
it starts after them and restarts with them. Server and machine learning are
pinned to `immich_version`; Postgres and Valkey to the digests of that
release's `docker-compose.yml`, so bump all of them together. The database
password goes to the containers in 0600 env files; Postgres takes it only when
it creates the database.

Immich's media lives in `immich_media_dir` (`/srv/immich`), mounted at `/data`:
`library` (the originals; the storage template moves uploads here), `upload`,
`thumbs`, `encoded-video`, `profile` and `backups` (the nightly database
dumps). Each folder is `<immich_media_dir>/<folder>` unless its
`immich_<folder>_dir` (`immich_library_dir`, `immich_encoded_video_dir`, ...)
points elsewhere; such a folder gets a mount of its own at `/data/<folder>`,
e.g. on another disk. The database (`immich_postgres_dir`) and the model cache
(`immich_ml_cache_dir`) stay under `/var/lib/selfhosted/immich`. The role
creates a missing directory (owner `selfhosted-immich`, 0750; the database's
0700) and never changes an existing one's owner or mode, so a directory you
create yourself must let Immich's account write to it.

The system config is rendered to `/var/lib/selfhosted/immich/config/immich.json`
(`IMMICH_CONFIG_FILE`) from the role's defaults with `immich_config`
deep-merged over them; a change restarts the server, and Immich's settings
page becomes read-only. The defaults turn off the three integrity checks (each
night they list every folder, stat every original, or read originals for an
hour), the external library scan and file watching; they turn on the storage
template, the nightly tasks, the daily database dump and machine learning
(smart search, faces and OCR). `immich_checksum_check: true` runs the checksum
check on the 1st of each month (up to an hour). Every other setting keeps
Immich's default; see Immich's config file docs for the keys.

Each container's environment is the role's with `immich_server_env`,
`immich_ml_env`, `immich_postgres_env` or `immich_redis_env` combined over it
(your keys win); a change restarts that container. Machine learning listens on
`IMMICH_HOST=0.0.0.0`: Immich's default `[::]` makes it crash-loop ("Address
family not supported") on a kernel without IPv6, as `afmigoo.provision.harden`
leaves it, and the private network has only IPv4 anyway.

`immich_server_resources`, `immich_ml_resources`, `immich_db_resources` (the
Postgres container) and `immich_redis_resources` each pass systemd
resource-control directives through to that container's `container_resources`,
e.g. `{MemoryMax: 2G}`.
`immich_systemd_slice` puts all four in one slice (`container_systemd_slice`):
they share `selfhosted-immich`, and a slice holds the account's whole systemd.

`immich_external_libraries` mounts host directories read-only into the server,
each `{host, path}` with `path` outside `/data`, `/config` and `/usr/src`
(e.g. `/external/archive`). Add the path as an External Library in Immich's
administration (External Libraries, import paths). The scheduled library scan
is off, so scan by hand (Scan on the library) after adding files.

`immich_user_groups` adds `selfhosted-immich` to existing host groups too
(e.g. an `s3_mount` mount's `group`), kept inside the server container with
`--group-add keep-groups` so it can read or write files that belong to the
group without owning them; machine learning doesn't get them, since it only
reads previews through the server's API. Each group must already exist; the
role doesn't create one.

Immich needs 6 GB of memory with machine learning (`immich_ml_enable`), 4 GB
without; turning it off later leaves the machine learning container running
until you stop it. Manage the containers as the account:

```sh
sudo -u selfhosted-immich XDG_RUNTIME_DIR=/run/user/$(id -u selfhosted-immich) systemctl --user status immich-server
sudo -u selfhosted-immich XDG_RUNTIME_DIR=/run/user/$(id -u selfhosted-immich) journalctl --user -u immich-server -f
```

#### Folders and external libraries on S3

The role knows nothing about S3, but any folder or external library can be an
`s3_mount` mount: point it at `/srv/s3/<name>`. A read-only library only needs
a shared `group`; a folder Immich writes to (`library` especially) needs
`owner: selfhosted-immich`, since Immich sets each file's modification time
after moving it there, which only the owner may do.

```yaml
  vars:
    immich_library_dir: /srv/s3/immich-library
    immich_external_libraries:
      - {host: /srv/s3/photo-archive, path: /external/archive}
    immich_user_groups: [selfhosted-s3]   # read photo-archive through its group
    s3_mount_enable: true
    s3_mount_buckets:
      - {name: immich-library, bucket: photos, prefix: library, owner: selfhosted-immich, umask: "007", ...}
      - {name: photo-archive, bucket: archive, read_only: true, umask: "007", ...}   # group: selfhosted-s3, the default
  roles:
    - role: afmigoo.selfhosted.s3_mount
    - role: afmigoo.selfhosted.immich
```

`photo-archive` keeps `group: selfhosted-s3` (the default) and `immich_user_groups`
puts `selfhosted-immich` in it, so the server can read it (umask `"007"` still
keeps other local accounts out); a container reaches the same group with
`container_host_mounts`. `immich-library` instead takes `owner: selfhosted-immich`,
since `group` alone doesn't let Immich set modification times (see S3 mounts
above); `s3_mount` neither adds an account to a group nor changes a mount's
owner itself.

`owner` must be an existing account, or `s3_mount` fails before it changes anything.
On a host with nothing on it yet, this can't be done in one
first run, since `immich-library`'s mount needs `selfhosted-immich` to exist
before `s3_mount` runs, and `selfhosted-immich` doesn't exist until the
`immich` role has run once: run `immich` (it creates the account; the first
run's `immich-library` folder lands on local disk, empty), then `s3_mount`
(the mount replaces it), then `immich` again (so the server picks up the
mount; it doesn't wait for one on its own). This hole closes once
`afmigoo.provision` has a `users` role to create accounts up front (planned);
for now, order the plays this way, or create the account yourself first (e.g.
`ansible.builtin.user: {name: selfhosted-immich, system: true}`) before the
very first run.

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
    # caddy_bind_addresses: [10.13.13.1]    # default []: every address
    # DNS-01 instead of HTTP-01/TLS-ALPN-01, e.g. for names pointing into a VPN:
    # caddy_acme_dns:
    #   module: github.com/caddy-dns/cloudflare
    #   provider: cloudflare {env.CLOUDFLARE_API_TOKEN}
    # caddy_acme_dns_resolvers: [1.1.1.1]  # for split-horizon DNS
    # caddy_secret_env:
    #   CLOUDFLARE_API_TOKEN: "{{ vault_cloudflare_token }}"
    # caddy_modules: [github.com/caddyserver/replace-response]  # built in with xcaddy
    # caddy_resources: {MemoryMax: 1G}      # passed through to the container's container_resources
    # caddy_systemd_slice: web              # run in selfhosted-web.slice (see Systemd slices)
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

Caddy binds every address unless `caddy_bind_addresses` lists some (IPv4,
rendered as Caddy's `default_bind`), e.g. a WireGuard address so that only
the VPN's peers reach it (see WireGuard). An address that an interface brings
up later, such as a VPN's, may not be there yet at boot. Caddy can't bind it
then and exits, and the service retries, with a growing delay, until it can
(see Container). Once
Caddy listens, the address going away and coming back (a VPN restart) needs no
restart of Caddy.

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

`caddy_modules` lists further Caddy modules to build in, as Go modules
(`github.com/caddyserver/replace-response`, optionally pinned with
`@version`). The role adds `caddy_acme_dns`'s module to them itself. With any
module it builds the image as described above, and builds it again (and
restarts Caddy) when the list changes; with none it pulls `caddy_image`.
`caddy list-modules --packages` inside the container shows what is built in,
and the `verification` entry point checks each listed module is there. A
module's own config (most add Caddyfile directives) goes in a site's `extra`,
raw, as the module's own docs give it; the role has no logic for any
particular module.

#### Recipes

[caddy-ratelimit](https://github.com/mholt/caddy-ratelimit) answers requests
over a limit with `429` and a `Retry-After` header, without reaching the
upstream; its counters live in Caddy's memory, so they survive a reload, not a
restart. Build it in and add its `rate_limit` directive to a site's `extra`
(per IP means per address Caddy sees: behind a VPN or proxy that NATs its
clients to one address, a per-IP limit becomes one global limit).

Immich (`immich_listen_address` `127.0.0.1`, `immich_port` 2283): 10 login or
first-admin sign-up attempts a minute per IP, the rest of the API (uploads,
thumbnails) unlimited:

```yaml
caddy_modules: [github.com/mholt/caddy-ratelimit]
caddy_sites:
  - address: photos.example.com
    upstream: 127.0.0.1:2283
    extra:
      - |
        rate_limit {
          zone immich_login {
            match {
              method POST
              path /api/auth/login /api/auth/admin-sign-up
            }
            key {remote_host}
            window 1m
            events 10
          }
        }
```

dufs (`dufs_listen_address` `127.0.0.1`, `dufs_port` 8080) checks HTTP Basic
credentials on every request, so there is no login request to single out: cap
the whole site per IP, well above what one listing or WebDAV sync needs:

```yaml
caddy_modules: [github.com/mholt/caddy-ratelimit]
caddy_sites:
  - address: files.example.com
    upstream: 127.0.0.1:8080
    extra:
      - |
        rate_limit {
          zone dufs_site {
            key {remote_host}
            window 1m
            events 600
          }
        }
```

The role never changes the host's network settings. It fails before touching
anything unless `net.ipv4.ip_unprivileged_port_start` is at or below the
lowest port Caddy binds (80), since a rootless process on the host network
can't bind below it. With `afmigoo.provision.harden`:
`harden_os_sysctl_overwrite: {net.ipv4.ip_unprivileged_port_start: 80}`.

It doesn't touch or check the firewall: open Caddy's ports over TCP yourself
(HTTP/3 also wants the HTTPS port over UDP), e.g. with
`harden_ufw_allowed_ports: [{port: 80}, {port: 443}]`.

### WireGuard

```yaml
- name: WireGuard
  hosts: storage
  gather_facts: false
  become: true
  vars:
    wireguard_enable: true
    # wireguard_interface: wg0              # default: wg-quick@wg0, files in /etc/wireguard
    # wireguard_port: 51820                 # default, UDP on every address; open it in the firewall
    # wireguard_address: 10.13.13.1/24      # default: the server's VPN address and the VPN subnet
    wireguard_endpoint: vpn.example.org     # only for the client configs the role prints
    # wireguard_private_key: "{{ vault_wireguard_key }}"   # default: generated once, kept on the host
    wireguard_peers:
      - name: phone
        public_key: "..."                   # wg pubkey on the device
        address: 10.13.13.2                 # in the VPN subnet
        # preshared_key: "{{ vault_phone_psk }}"   # optional, wg genpsk
      - name: laptop
        public_key: "..."
        address: 10.13.13.3
    wireguard_allowed_ports:                # default []: peers reach nothing
      - port: 443                           # proto: tcp by default
      - {port: 443, proto: udp}             # HTTP/3
    # Caddy serves the peers only, on the VPN address
    caddy_enable: true
    caddy_acme_email: admin@example.com
    caddy_bind_addresses: [10.13.13.1]
    # caddy_acme_dns: ...                   # DNS-01: the CA can't reach Caddy on the VPN address (see Caddy)
    caddy_sites:
      - address: photos.example.com         # a DNS record pointing at 10.13.13.1
        upstream: 127.0.0.1:2283
  roles:
    - role: afmigoo.selfhosted.wireguard    # first: Caddy needs the address to be up
    - role: afmigoo.selfhosted.caddy
```

WireGuard runs on the host: the role installs `wireguard-tools` and
`nftables`, loads the `wireguard` kernel module
(`/etc/modules-load.d/selfhosted-wireguard.conf`), writes
`/etc/wireguard/wg0.conf`, `wg0.key` and `wg0.nft` (root-only) and enables
`wg-quick@wg0`, which a change to any of them restarts. Peers reach the
server's address, `10.13.13.1`, on `wireguard_allowed_ports` and nothing else.
wg-quick loads the role's nftables table `inet wireguard_wg0` before `wg0`
comes up and deletes it once `wg0` is down. It drops everything that comes in
on `wg0` but replies and the allowed ports on `10.13.13.1`. That includes the
host's other addresses, which the kernel would otherwise answer on any
interface (its LAN and public addresses, and `127.0.0.1`, which the kernel
drops anyway while `route_localnet` is off). It also forwards nothing to or from
`wg0`, so peers can't reach each other or anything beyond the host. IPv4 only;
IPv6 from peers is dropped. With the default `wireguard_allowed_ports: []` the
tunnel comes up and peers reach nothing. Anything that flushes the whole
nftables ruleset (`nft flush ruleset`, or `nftables.service` starting with
Debian's stock `/etc/nftables.conf`) removes the table until `wg-quick@wg0`
restarts; the `verification` entry point checks that it is loaded.

The apps stay on `127.0.0.1` (their roles' default `<role>_listen_address`).
Whatever peers should reach binds the VPN address, e.g. Caddy with
`caddy_bind_addresses: [10.13.13.1]` (and `wireguard_allowed_ports: [{port:
443}]`). A peer then has to break into Caddy before it can reach any app
behind it. A port listed here that nothing binds on `10.13.13.1` (or on
`0.0.0.0`) is refused.

Nothing orders Caddy after `wg-quick@wg0` (a rootless
container's user unit can't order itself after a system unit). At boot, while
`10.13.13.1` isn't up yet, the service can't bind it and exits, and it retries
with a growing delay until `wg0` is up (see Container). Once it listens, `systemctl restart
wg-quick@wg0` needs no restart of the service: it serves the tunnel again as
soon as the address is back. Run the wireguard role before the caddy role: its
run fails while Caddy can't start.

The role doesn't touch or check the host's firewall, and an accept in its own
table doesn't override another firewall's drop. So the firewall has to allow
`wireguard_port` over UDP and each allowed port on `wg0`, e.g. with ufw:

```sh
ufw allow 51820/udp
ufw allow in on wg0 to 10.13.13.1 port 443 proto tcp
```

Caddy then needs no public 80 and 443.

Without `wireguard_private_key` the server generates its key on the first run
and keeps it in `/etc/wireguard/wg0.key`; back it up, since a new key means
new client configs. Setting `wireguard_private_key` later replaces a generated
key (a dated backup stays next to it). Each run prints a client config per peer
with the server's public key and `AllowedIPs = 10.13.13.1/32` (peers route only
the server's address through the tunnel); fill in the device's own private key
(`wg genkey` on the device, `wg pubkey` for the `public_key` above) and its
preshared key if it has one, which the output leaves out. Keep the VPN subnet
clear of the host's LAN.

### Systemd slices

```yaml
- name: Systemd slices
  hosts: storage
  gather_facts: false
  become: true
  vars:
    systemd_slice_enable: true
    # systemd_slice_prefix: selfhosted-     # default; '' for bare names
    systemd_slice_slices:
      # Slices systemd already has get a drop-in (unit: the full unit name)
      - unit: system.slice                  # sshd, journald, s3_mount and the other host services
        resources: {CPUWeight: 400, MemoryLow: 512M}
      - unit: user.slice                    # logins, and rootless containers without a slice
        resources: {MemoryHigh: 2G, MemoryMax: 3G}
      - unit: selfhosted.slice              # the parent of every selfhosted-<name>.slice below
        resources: {MemoryHigh: 10G, MemoryMax: 12G, TasksMax: 4096}
      # Slices of the role's own get a unit file, selfhosted-<name>.slice
      - name: media                         # selfhosted-media.slice
        resources: {MemoryMax: 6G, IOWeight: 50}   # IOWeight only with an IO scheduler that honours it (BFQ)
        # extra: []                         # raw [Slice] lines, after resources
      - name: media-photos                  # selfhosted-media-photos.slice, a child of media
        resources: {MemoryMax: 4G}
      - name: web
        resources: {MemoryMax: 1G}
      # - name: old
      #   state: absent                     # removes the unit; fails while anything is still in the slice
    # Then, in the app roles' vars (the name without the prefix):
    immich_systemd_slice: media-photos
    dufs_systemd_slice: media
    caddy_systemd_slice: web
  roles:
    - role: afmigoo.selfhosted.systemd_slice   # first: the app roles check their slice exists
    - role: afmigoo.selfhosted.immich
    - role: afmigoo.selfhosted.dufs
    - role: afmigoo.selfhosted.caddy
```

A slice is a node in the kernel's cgroup tree whose limits cover everything
under it. An entry with `name` gets a unit file of its own,
`/etc/systemd/system/<prefix><name>.slice`, holding `resources` as
`<key>=<value>` lines (`man systemd.resource-control` for the directives)
and then the `extra` lines. A dash in a unit name makes it a child of the
slice named by what comes before it, so `media-photos` sits under `media`,
counts towards its limits as well as its own, and every slice of the
role's own sits under `selfhosted.slice`:

```
-.slice
├── system.slice                    host services (sshd, s3_mount, systemd_service units)
├── user.slice                      logins, and rootless containers without a slice
└── selfhosted.slice                made up by systemd; no limits until an entry gives it some
    ├── selfhosted-media.slice
    │   └── selfhosted-media-photos.slice
    └── selfhosted-web.slice
```

An entry with `unit` instead names a slice systemd already has, or makes up
itself as `selfhosted.slice` (it has no unit file, so it limits nothing until
an entry `unit: selfhosted.slice` gives it limits). The role writes
`/etc/systemd/system/<unit>.d/50-selfhosted-resources.conf` for it and never
touches the slice's own unit. A `name` whose unit systemd already has (with
prefix `''`, `name: user`, or one of the built-in `-.slice`, `init.slice`
and `system.slice`) fails; give it as `unit` instead. Every file the role
writes carries the line `# Managed by afmigoo.selfhosted.systemd_slice`,
and the role replaces or removes a file at one of its paths only when it
has that line: an admin's own unit file there (a `systemctl edit --full`
copy, say) makes it fail instead.

The example above is a profile for a host that runs apps next to its own
services: `system.slice` gets more CPU than its siblings when the CPU is
busy (`CPUWeight=400`, the default is 100) and keeps 512 MiB the kernel
reclaims only when nothing else is left (`MemoryLow=`), so sshd and the
S3 mounts stay responsive while the apps are under pressure; the apps
together are throttled above 10 GiB and killed above 12 GiB, and each slice
has its own cap. Weights only share a busy CPU, they never idle it, which
is why the profile has no `CPUQuota=`. cgroup v2 caps a child's effective
`MemoryLow=` (and `MemoryMin=`) at its parent's, so protection given to
`selfhosted-media.slice` counts only once `selfhosted.slice` has at least as
much. Rootless containers outside a slice of their own run in `user.slice`,
so limits there cover them and logins together; `user.slice` above caps
both at 3 GiB.

A user's systemd that moves out of `user-<uid>.slice` also leaves that
slice's limits behind: systemd's `TasksMax=33%` of the kernel's task limit
for each user (`user-.slice.d/10-defaults.conf`) and any cap on
`user.slice`. Containers in a slice of the role's own are limited only by
that slice and its parents, so give `selfhosted.slice` a `TasksMax=` (the
profile's 4096) besides its memory caps, against a fork bomb in one
container taking the host's task limit.

IO limits (`IOWeight=`, `IOReadBandwidthMax=`, ...) work only on
system-level slices and units, such as the slices here and
`systemd_service` units: a user's systemd gets only the pids, memory and
cpu controllers delegated, so IO directives in `container_resources` or an
app role's `<app>_resources` do nothing for a rootless container. On a
slice they cover everything in it, containers included, and only with an IO
scheduler that honours them (`IOWeight=` needs BFQ; the default for most
disks, none or mq-deadline, ignores weights).

A container joins a slice with `container_systemd_slice` (an app role's
`<app>_systemd_slice`) and a host service with `systemd_service_slice` (the
S3 mounts with `s3_mount_systemd_slice`), each the slice's name without the
prefix; their prefix variables default to
`systemd_slice_prefix`, so set that in the inventory when you change it. A
unit in a slice systemd has no unit file for runs in an implicit one without
limits, so both roles fail while the slice's unit file is missing (in check
mode they only say so): run `systemd_slice` first. A container's slice moves
its user's whole systemd (see Container below).

The role reloads systemd once for the whole list. That updates the limits
systemd reports for a slice that is already running, but not the cgroup
files the kernel enforces, so the role then starts a throwaway unit
(`systemd-run --slice=<unit> /bin/true`) in each running slice whose file
changed, which makes systemd write them; nothing in the slice restarts. The
`verification` entry point checks only that systemd has loaded the role's
files, not the limits the kernel enforces.

`state: absent` stops a `name`'s slice and removes its unit, but fails while
anything would end up in an implicit slice without limits: a unit systemd
has loaded in it (`SliceOf=`: one that runs there or has `Slice=<unit>`,
child slices included), or the unit file of a child slice
(`/etc/systemd/system/<name>-*.slice`), unless the same run removes that
child too. It also fails while an entry the run keeps is a child of one it
removes. A unit file that sets `Slice=<unit>` but isn't loaded (disabled,
never started) isn't seen. Move those units to another slice (or none)
first.
For a `unit` it removes only the role's drop-in, and the slice's limits go
back to systemd's defaults.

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
    # container_resources: {}                   # systemd resource limits, e.g. {MemoryMax: 2G, CPUQuota: 200%}
    # container_service_extra: []               # raw [Service] lines, after (and overriding) the role's
    # container_network: ""                     # private Quadlet network shared by the user's containers
    # container_network_extra: []               # raw [Network] lines, e.g. [Subnet=10.89.0.0/24]
    # container_systemd_slice: ""               # e.g. media: the user's systemd in selfhosted-media.slice (below)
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
`TimeoutStartSec=`. `container_resources` writes systemd resource-control
directives into `[Service]` as given, e.g. `{MemoryMax: 2G, CPUQuota: 200%}`;
the role carries no mapping from these to anything else, so check `man
systemd.resource-control` for the directive names. This needs no pods, so it works on podman 4.4+ (Ubuntu
24.04 has 4.9). Every container on a network must pass the same
`container_network_extra`; podman creates the network once, so a change needs
`podman network rm` with its containers stopped. With a network the role
creates `/var/lib/cni` if it's missing: podman 4 otherwise hides all of
`/var/lib` from a rootless network, and with it the account's network
configs, so the containers fail with "network not found". The account's comment is
taken from its home's name, and a build context is `~/build-<name>` when the
home isn't named after the container.

`container_systemd_slice` puts the container in a slice from
`afmigoo.selfhosted.systemd_slice`, by its name without the prefix
(`container_systemd_slice_prefix`, by default `systemd_slice_prefix`, else
`selfhosted-`). A rootless container runs under its user's systemd,
`user@<uid>.service`, which sits in `user.slice`; the role puts that unit
itself in the slice with a root-owned drop-in,
`/etc/systemd/system/user@<uid>.service.d/50-selfhosted-slice.conf`
(`[Service]` `Slice=`). So the slice holds every container of the account:
calls that share a `container_user` must pass the same slice, and the role
fails when two calls in one run disagree. It can only check that within one
run: a later run (another playbook, say) that passes another slice for the
same account moves it there, with a warning. The role also fails when
another drop-in on `user@<uid>.service` (e.g. from `systemctl edit`) sets
`Slice=` to something else, since that one wins. Moving a running unit to
another slice takes a restart, so when the user's systemd doesn't run where
it should (in the slice, or in `user-<uid>.slice` for `""`, which removes the
drop-in) the role restarts it, and with it all of the account's containers;
a run interrupted before that restart catches up on the next run. A change
of the account's groups (`container_host_mounts`' `group`) in the same call
shares that one restart. The role fails while the slice has no unit file,
since systemd would quietly make up one without limits; run `systemd_slice`
first. Out of `user-<uid>.slice`, the account loses systemd's per-user
`TasksMax=33%` and any limits on `user.slice` (see Systemd slices).
`container_resources` still limits each container on its own, inside the
slice.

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
container off the empty directory underneath: it retries with a growing
delay, with no start limit, until the mount is up (user units can't order themselves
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

Every container's unit restarts after it stops or fails to start, without a
start limit and with exponential backoff (`Restart=always`, `RestartSec=5`,
`RestartSteps=10`, `RestartMaxDelaySec=600`, `StartLimitIntervalSec=0`): the
delays are 5 s, 8, 13, 21, 34, 55, 88, 143, 230 and 372 s, then 10 minutes
each time. systemd resets the count only on a manual start or restart (and at
boot), not once the container has run fine for a while, so after ten
restarts the next one waits 10 minutes; `systemctl --user restart` (as the
service user) starts it at once and resets the count. Changing the defaults
per container goes through `container_service_extra`. That also covers a port published on an address
that an interface brings up later (`container_ports:
["10.13.13.1:8080:80/tcp"]`, a VPN's address): at boot, before the address
exists, the port can't bind and the container fails to start, and a retry
brings it up once the address is there. A running container keeps its port
when the address goes away and comes back.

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
    # systemd_service_slice: media                      # run in selfhosted-media.slice (see Systemd slices)
    # systemd_service_state: absent                     # stop, disable, remove the unit and env file
  tags: [myservice]
```

The lines are written as given, so `%` and `$` in `Exec` lines need doubling
(`%%`, `$$`) to reach the command literally; a later single-value setting
overrides the role's default. systemd reads the env file as root before it
drops to `User=`, so the service user can't read it. A changed unit or env
file restarts the service. `absent` keeps the user and its home, since other
units may share them (they must then also share `systemd_service_home`).
`systemd_service_slice` writes `Slice=<prefix><name>.slice` into `[Service]`,
the prefix from `systemd_service_slice_prefix` (by default
`systemd_slice_prefix`, else `selfhosted-`); the role fails while that slice
has no unit file (see Systemd slices).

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

`extensions/molecule/` has two scenarios per role (`container`, `systemd_service`, `systemd_slice`, `s3_mount`, `caddy`,
`minecraft`, `dufs`, `immich`, `wireguard`): `<role>-defaults` runs it with only the variables it requires, from `roles/<role>/vars/test.yml`
(`import_role` with `vars_from: test`), and `<role>-full` with every feature at once, from
`roles/<role>/vars/test-full.yml` (the role never loads these files itself). Each boots its VMs with
vagrant-libvirt (Debian 13, Ubuntu 24.04 and 26.04 unless noted), runs prepare, converge, idempotence and verify
on all of them at once, and destroys them. The `caddy`, `s3_mount`, `systemd_service`, `systemd_slice`, `dufs` and `wireguard` scenarios, `immich-defaults` and
`playbook-systemd_slice` also run converge in check mode on the fresh hosts first.

Keep the tests small. `prepare.yml` only provides what the role needs on a fresh host (podman, the Garage S3
server for `s3_mount`, a tmpfs with a file for `dufs`, a backend, the lowered `net.ipv4.ip_unprivileged_port_start` and a dummy interface's address for `caddy`, the same
address for `container`, `wireguard-tools`, HTTP servers on every address and WireGuard clients in network namespaces
for `wireguard`). When a
`-full` scenario needs more on the host, its own `prepare.yml` imports its `<role>-defaults` scenario's (if there is
one) and adds it, such as the slice unit that stands in for one from `systemd_slice`. `verify.yml` is a read-only smoke test from the
outside: the role's `verification` entry point (unit active, container running, bucket mounted, port open), plus
an HTTP request or a file the role writes where that's quick. It never restarts, reconfigures or re-runs the role.
Whether systemd did its job (a unit runs in its slice, a limit reached the cgroup) is checked only there, against the
literal values in the test vars; the roles' `verification` entry points check that systemd was configured.

- `caddy-full` compiles Caddy with the Cloudflare DNS module and `caddy-ratelimit` (`caddy_modules`), and checks that
  the 4th request a minute to a site's raw `rate_limit` block gets 429, so it needs 1 vCPU and 2 GiB per VM (6 GiB);
  the other scenarios get 1 vCPU each, 1 GiB for Debian and 2 GiB for Ubuntu (5 GiB).
- `minecraft-defaults` builds the Paper server image and starts it with a 1 GiB heap (2 vCPU and 3 GiB each: 6 vCPU,
  9 GiB). Its first start downloads and patches the server, so the run takes a while. `minecraft-full` uses the
  Fabric backend with two mods, on Debian 13 only.
- `immich-defaults` runs Immich without machine learning, `immich-full` runs it
  with machine learning (smart search, faces and OCR off, so no models are downloaded), a folder off the media dir
  and an external library; both need 2 vCPU and 3 GiB each (9 GiB, so usually `SERIAL=1`).
- `systemd_slice-full` puts drop-ins on `system.slice`, which is running, so verify reads its new limits back from
  its cgroup files, and on the parent systemd makes up for the role's own slices; `systemd_slice-defaults` and
  `systemd_slice-full` need nothing on the host and have no `prepare.yml`. `playbook-systemd_slice` runs the
  `systemd_slice` playbook with the role's `vars/test.yml`.
- `playbook-minecraft_from_scratch` tests the `minecraft_from_scratch` playbook with the roles
  it pulls in from `afmigoo.provision`: no `prepare.yml`, so the playbook sets up
  and hardens bare hosts and installs podman, then the verify playbooks of both collections check
  every role it ran. Playbook scenarios are named `playbook-<playbook>`:
  `converge.yml` and `verify.yml` start with a play that loads each role's
  `vars/test.yml` with `include_vars`, and set what the dependency roles need
  as `vars:` on their `import_playbook`. 2 vCPU and 3 GiB each, like `minecraft-defaults`.
  `playbook-immich_from_scratch` does the same for `immich_from_scratch`, with machine learning on, so it also
  checks that it starts on a hardened host without IPv6.

```sh
make test-minecraft-defaults           # one scenario (molecule test -s minecraft-defaults)
make test                              # all of them, one scenario at a time (molecule test --all)
make test-minecraft-defaults SERIAL=1  # one platform at a time, only one VM up (molecule test -p ...)
make destroy                           # clean up after an interrupted run
```

On a host that can't fit a scenario's VMs at once (`minecraft-defaults` needs 9 GiB),
add `SERIAL=1`: each platform runs the whole sequence on its own, so the run
needs one VM's memory but takes about three times as long. Don't pass
`--workers` above 1 on a small host. The passwords and keys in
`roles/*/vars/test*.yml` are throwaways, allowlisted for gitleaks in
`.gitleaks.toml`.

Role conventions (variable prefixes, layout, check mode, tags, handlers) follow
the `ansible-roles` guide in afmigoo.provision (`docs/ansible-roles/SKILL.md`).
