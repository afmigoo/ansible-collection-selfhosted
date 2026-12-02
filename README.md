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
| `afmigoo.selfhosted.dufs` | dufs file server (web UI and WebDAV) on `127.0.0.1:8080` for a reverse proxy, run with `container`; one root per instance, such as an `s3_mount` bucket, accounts with SHA-512 crypt password hashes in a 0600 config file, upload on, delete, search and zip off by default |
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
| `afmigoo.selfhosted.dufs` | `dufs` |
| `afmigoo.selfhosted.dufs_from_scratch` | `afmigoo.provision.base`, `harden` and `podman`, then `dufs` |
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
with only ssh and the app's port open (Caddy's 80 and 443 for dufs). The first run reboots the host. Pass `-e harden_enable=false` to skip it; extra vars are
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
(cache in `/var/cache/selfhosted-s3/<name>`, at most `cache_max_size`, files
dropped after 24 hours) and a one-minute directory cache, so objects added
behind its back show up within a minute. Files show as `selfhosted-s3`'s with
mode 0664 (directories 0775): its group may write, other users only read. A
container gets in with `container_host_mounts` and `group: selfhosted-s3`.

`rclone_args` tunes the rest of `rclone mount`: it is combined over the
role's defaults (`vfs_cache_max_age: 24h`, `dir_cache_time: 1m`), each key
rendered as `--key-with-dashes=value`, `true` as a bare flag, and `false` or
null leaving the option out. The flags the layout above depends on (cache
mode and dir, `--allow-other`, `--default-permissions`, uid, gid, umask,
`--read-only`, `--vfs-cache-max-size`) are rendered by the role; nothing
stops you from repeating one in `rclone_args`, where it wins, but the mount
may then no longer behave as described here.
The credentials are rclone `RCLONE_CONFIG_S3_*` variables in the unit's
root-only env file; there is no `rclone.conf`. The bucket must exist already,
since the remote doesn't try to create it (bucket-scoped R2 tokens can't).

The directory under each mount belongs to `selfhosted-s3` with mode 0700
(`fusermount3` needs the mounting user to own it), so nothing lands on the
local disk while the bucket isn't mounted. Stopping a unit unmounts it,
waiting up to 5 minutes for uploads; what's left in the cache uploads on the
next start. The units have no systemd sandboxing: a private mount namespace
would hide the mount from the host, and `NoNewPrivileges=` breaks the setuid
`fusermount3`. Where an AppArmor profile confines `fusermount3` to a few
directories (Ubuntu 26.04), the role allows `/srv/s3/*` in
`/etc/apparmor.d/local/fusermount3` and reloads the profile.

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
syncing its camera folder over WebDAV, say), use a main bucket and a
disposable Immich bucket:

- The main bucket holds your files. It is mounted once, without a prefix;
  dufs serves that mount read-write, and the phone syncs its photos into a
  folder of it (e.g. `Photos/Phone`) through dufs' WebDAV, with any WebDAV
  sync app.
- Immich gets the same mount read-only, as one external library over the
  whole bucket, and never writes to it.
- Immich's own data (`library`, `thumbs`, `encoded-video`, `backups`) goes to
  a second bucket that you can lose: that loses the database dumps (albums,
  faces, favourites), never the photos, which Immich can index again.
  Uploads, profile pictures, Postgres, Valkey, the model cache and the logs
  stay on local disk (the role's defaults).

```yaml
- name: dufs and Immich on one main bucket
  hosts: storage
  gather_facts: false
  become: true
  vars:
    s3_mount_enable: true
    s3_mount_buckets:
      - &r2
        name: main                          # /srv/s3/main, shared by dufs and Immich
        bucket: main                        # no prefix: the whole bucket
        provider: Cloudflare
        endpoint: https://<account id>.r2.cloudflarestorage.com
        access_key_id: "{{ vault_r2_access_key_id }}"
        secret_access_key: "{{ vault_r2_secret_access_key }}"
        cache_max_size: 5G
        # owner and umask stay the defaults: selfhosted-s3, whose group both services join
      # The disposable Immich bucket, one prefix mount per folder, at the immich_<folder>_location defaults
      - &immich
        <<: *r2
        name: immich-library
        bucket: immich
        prefix: library
        owner: selfhosted-immich
        umask: "007"
        cache_max_size: 1G
        rclone_args: {dir_cache_time: 168h, vfs_fast_fingerprint: true, s3_chunk_size: 64M}
      - {<<: *immich, name: immich-thumbs, prefix: thumbs, cache_max_size: 1500M}
      - {<<: *immich, name: immich-encoded-video, prefix: encoded-video, cache_max_size: 256M}
      - {<<: *immich, name: immich-backups, prefix: backups, cache_max_size: 256M}
    dufs_enable: true
    dufs_host_mounts:
      - {host: /srv/s3/main, path: /srv/data, read_only: false, group: selfhosted-s3}
    dufs_users: [...]
    immich_enable: true
    immich_db_password: "{{ vault_immich_db_password }}"
    immich_external_mounts:                 # read-only by default
      - {host: /srv/s3/main, path: /external/main, group: selfhosted-s3}
    immich_config:
      library:
        watch: {enabled: true}              # index what dufs writes, within seconds
        scan: {enabled: true, cronExpression: "0 3 * * *"}   # nightly, for changes made around the mount
  tasks:
    - name: Create Immich's account, which owns the files in its mounts
      ansible.builtin.include_role:
        name: afmigoo.selfhosted.immich
        tasks_from: user
    - name: Mount the buckets
      ansible.builtin.include_role:
        name: afmigoo.selfhosted.s3_mount
    - name: Run dufs
      ansible.builtin.include_role:
        name: afmigoo.selfhosted.dufs
    - name: Run Immich
      ansible.builtin.include_role:
        name: afmigoo.selfhosted.immich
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

Immich must not accept uploads, or they would go to the disposable bucket
(the storage template moves them into `library`). Set each user's storage
quota to 0 in Immich's administration (Users, edit; or `PUT
/api/admin/users/<id>` with `{"quotaSizeInBytes": 0}`); new users start
unlimited, so do it for every user you add. Uploads (`POST /api/assets`) then
fail with 400 "Quota has been exceeded!" and nothing lands on disk, while the
external library's assets don't count toward the quota and stay visible.
Profile pictures (`POST /api/users/profile-image`) ignore the quota; they go
to local disk. Keep the phone app's backup off. As a backstop that survives a
reset of Immich's database, refuse the upload endpoints in Caddy, in the
Immich site's `extra`:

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
    container_env: {TZ: UTC}
    container_secret_env: {API_TOKEN: "{{ vault_myapp_token }}"}   # 0600 EnvironmentFile
    container_extra: ["PodmanArgs=--stop-timeout=30"]              # raw [Container] lines
    # container_unit_extra: []                  # raw [Unit] lines, e.g. ordering (see below)
    # container_service_extra: []               # raw [Service] lines, after (and overriding) the role's
    # container_network: ""                     # private Quadlet network shared by the user's containers
    # container_network_extra: []               # raw [Network] lines, e.g. [Subnet=10.89.0.0/24]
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

`extensions/molecule/` has two scenarios per role (`container`, `systemd_service`, `s3_mount`, `caddy`,
`minecraft`, `dufs`): `<role>-defaults` runs it with only the variables it requires, from `roles/<role>/vars/test.yml`
(`import_role` with `vars_from: test`), and `<role>-full` with every feature at once, from
`roles/<role>/vars/test-full.yml` (the role never loads these files itself). Each boots its VMs with
vagrant-libvirt (Debian 13, Ubuntu 24.04 and 26.04 unless noted), runs prepare, converge, idempotence and verify
on all of them at once, and destroys them. The `caddy`, `s3_mount`, `systemd_service` and `dufs` scenarios also run
converge in check mode on the fresh hosts first.

Keep the tests small. `prepare.yml` only provides what the role needs on a fresh host (podman, the Garage S3
server for `s3_mount`, a tmpfs with a file for `dufs`, a backend and the lowered `net.ipv4.ip_unprivileged_port_start` for `caddy`), and a
`-full` scenario reuses its `<role>-defaults` scenario's `prepare.yml`. `verify.yml` is a read-only smoke test from the
outside: the role's `verification` entry point (unit active, container running, bucket mounted, port open), plus
an HTTP request or a file the role writes where that's quick. It never restarts, reconfigures or re-runs the role.

- `caddy-full` compiles Caddy with the Cloudflare DNS module, so it needs 1 vCPU and 2 GiB per VM (6 GiB);
  the other scenarios get 1 vCPU each, 1 GiB for Debian and 2 GiB for Ubuntu (5 GiB).
- `minecraft-defaults` builds the Paper server image and starts it with a 1 GiB heap (2 vCPU and 3 GiB each: 6 vCPU,
  9 GiB). Its first start downloads and patches the server, so the run takes a while. `minecraft-full` uses the
  Fabric backend with two mods, on Debian 13 only.
- `playbook-minecraft_from_scratch` tests the `minecraft_from_scratch` playbook with the roles
  it pulls in from `afmigoo.provision`: no `prepare.yml`, so the playbook sets up
  and hardens bare hosts and installs podman, then the verify playbooks of both collections check
  every role it ran. Playbook scenarios are named `playbook-<playbook>`:
  `converge.yml` and `verify.yml` start with a play that loads each role's
  `vars/test.yml` with `include_vars`, and set what the dependency roles need
  as `vars:` on their `import_playbook`. 2 vCPU and 3 GiB each, like `minecraft-defaults`.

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
