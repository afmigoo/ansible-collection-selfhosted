# afmigoo.selfhosted

Building blocks for running self-hosted apps on Debian 13 and Ubuntu (24.04,
26.04): rootless podman containers as Quadlet units under one system account
per app, host services as systemd units, and systemd slices with resource
limits. The collection holds no app of its own; your playbooks describe the
apps (images, config files, ports) and call these roles.

## Contents

| Role | What it does |
|------|--------------|
| `afmigoo.selfhosted.app` | One app: its account (default `selfhosted-<name>`, home `/var/lib/selfhosted/<name>`) with a subuid/subgid range and lingering, the directories and config files it owns, and its containers, one Quadlet unit each, optionally on a private network and in a slice. Restarts what changed, removes containers you drop from the list, `app_state: absent` takes the app down |
| `afmigoo.selfhosted.systemd_service` | One host service: a systemd system unit under its own account (default `selfhosted-<name>`), from raw `[Unit]` and `[Service]` lines, with the files it owns and secrets in a root-only EnvironmentFile; `state: absent` removes it |
| `afmigoo.selfhosted.systemd_slice` | Systemd slices with resource limits: a unit file `selfhosted-<name>.slice` per slice of its own (children of `selfhosted.slice`), a drop-in for slices systemd already has (`system.slice`, `user.slice`, `selfhosted.slice`); changed limits reach running slices without a restart. Apps and host services join one with `app_systemd_slice` and `systemd_service_slice` |

Call each role with `include_role` (or `roles:`) and its variables; there are
no `<role>_enable` gates. Options are documented in each role's
`meta/argument_specs.yml` (`ansible-doc -t role afmigoo.selfhosted.<role>`),
and each role has a `verification` entry point (`tasks_from: verification`)
that checks what it set up.

`app` needs podman >= 4.4 (Quadlet) on the host and doesn't install it;
`afmigoo.provision.podman` does. It installs `acl`: when Ansible logs in as a
user other than root, it needs `setfacl` to run tasks as the app's account.
Debian 12 is not supported: its podman 4.3 has no Quadlet. Firewall rules are
up to you (e.g. `harden_ufw_allowed_ports` in `afmigoo.provision.harden`).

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

### App

An app is one account with its containers. A playbook in your inventory
describes it:

```yaml
- name: Immich
  hosts: media
  gather_facts: false
  become: true
  tasks:
    - name: Run Immich
      ansible.builtin.include_role:
        name: afmigoo.selfhosted.app
      vars:
        app_name: immich                    # account selfhosted-immich, home /var/lib/selfhosted/immich
        app_network: true                   # podman network "immich"; containers reach each other by name
        # app_network_extra: [Subnet=10.89.0.0/24]
        # app_systemd_slice: media          # the account's systemd in selfhosted-media.slice (see Systemd slices)
        # app_bind: 127.0.0.1               # default address of published ports
        app_directories:                    # relative to the home; created when missing, then left alone
          - {path: postgres, mode: "0700"}
          - {path: model-cache}
          - {path: /srv/immich}             # absolute paths work too
        app_files:                          # owned by the account, written before the containers start
          - path: config/immich.json
            content: "{{ immich_config | to_json }}"
            restart: [server]               # default: every container
          # - {path: config/other.yml, template: templates/other.yml.j2, mode: "0640"}
        app_containers:
          - name: postgres                  # unit postgres.service, container postgres
            image: ghcr.io/immich-app/postgres:14-vectorchord0.4.3-pgvectors0.2.0
            volumes: ["postgres:/var/lib/postgresql/data"]   # relative host path: under the home
            env: {POSTGRES_USER: postgres, POSTGRES_DB: immich}
            secret_env: {POSTGRES_PASSWORD: "{{ vault_immich_db_password }}"}
            extra: ["PodmanArgs=--shm-size=128m --stop-timeout=60"]
          - name: redis
            image: docker.io/valkey/valkey:8
          - name: ml
            image: ghcr.io/immich-app/immich-machine-learning:v2.3.1
            volumes: ["model-cache:/cache"]
            resources: {MemoryMax: 4G}
          - name: server
            image: ghcr.io/immich-app/immich-server:v2.3.1
            ports: ["2283:2283/tcp"]        # on app_bind: 127.0.0.1:2283
            volumes: ["/srv/immich:/data", "config:/config:ro"]
            env: {DB_HOSTNAME: postgres, REDIS_HOSTNAME: redis, IMMICH_CONFIG_FILE: /config/immich.json}
            secret_env: {DB_PASSWORD: "{{ vault_immich_db_password }}"}
            requires: [postgres, redis]     # Requires= and After=
            service_extra: [TimeoutStartSec=900]
            # host_mounts: [{host: /srv/s3/photos, path: /external, group: photos, unit: rclone-photos.service}]
            # build: {containerfile: "...", files: {}}   # instead of image: built as localhost/<name>:latest
            # unit_extra: []                # raw [Unit] lines
```

`app_containers` entries take `name` and exactly one of `image` and `build`;
everything else is optional. Container and unit names are used as given,
without a prefix: each app has its own account, so two apps can each have a
`postgres`. Each container is a Quadlet unit in
`<home>/.config/containers/systemd/<name>.container`, started in list order;
`requires` adds `Requires=` and `After=`, so a container starts after, and
stops with, the ones it names. Published ports without an address of their
own listen on `app_bind` (`127.0.0.1` by default), for a reverse proxy in
front; `"0.0.0.0:8080:80/tcp"` publishes on every interface. A relative host
path in `volumes` is under the home and must belong to the account (create
it with `app_directories`); podman named volumes aren't available. `env` is
written into the unit with `%` and `$` escaped, so values reach the container
literally; `secret_env` goes to `<home>/.config/containers/<name>.env`
(0600, never logged). `resources` are systemd resource-control directives
written into `[Service]` as given (`man systemd.resource-control`), and
`extra`, `unit_extra` and `service_extra` raw lines for `[Container]`,
`[Unit]` and `[Service]`, the last after the role's own so a single-value
setting there wins.

`app_directories` creates directories the account owns; a directory that
exists keeps its owner and mode, since it may hold data or be a mountpoint.
Their missing parents are created too: inside the home owned by the account
(0750), elsewhere by root (0755), so that `{path: /srv/s3/photos}` makes only
`photos` the account's and other accounts can still reach it. `app_files`
writes files the account owns (default mode 0600) from `content` or a
`template`, before any container starts; a missing parent is created 0750.
File contents are kept out of the log; the role lists the changed paths
instead.

`template` is looked up like `ansible.builtin.template`'s `src`: a relative
path is tried in the role's `templates/` and then in the `templates/`
directory next to the playbook, so `templates/<file>.j2` works when the
templates sit beside your playbooks. An inventory that keeps them elsewhere
(say `playbooks/` and `templates/` side by side) gives an absolute path:
`template: "{{ playbook_dir }}/../templates/Caddyfile.j2"`. The template
sees your play's variables.

What restarts: a container whose image (pulled or rebuilt), unit or secrets
changed, and every container a changed file's `restart` names (not set:
every container of the app; `[]`: none). The restarts go to systemd as one
job, so it orders them by `requires`. `app_restart: true` restarts every
container regardless. For anything else, such as reloading instead of
restarting, the role sets `app_changed_files` to the paths of the files it
changed in that call:

```yaml
- name: Run Caddy
  ansible.builtin.include_role:
    name: afmigoo.selfhosted.app
  vars:
    app_name: caddy
    app_files:
      - {path: etc/Caddyfile, template: "{{ playbook_dir }}/../templates/Caddyfile.j2", restart: []}
    app_containers: [...]

- name: Reload Caddy for a changed Caddyfile
  ansible.builtin.command: podman exec caddy caddy reload --config /etc/caddy/Caddyfile
  become: true
  become_user: selfhosted-caddy
  environment:
    XDG_RUNTIME_DIR: /run/user/{{ ansible_facts.getent_passwd['selfhosted-caddy'][1] }}
  when: "'/var/lib/selfhosted/caddy/etc/Caddyfile' in app_changed_files"
```

The account belongs to the app. A container that's no longer in
`app_containers` is stopped, its failed state (if it exited non-zero) reset,
and its unit and env file removed (its image and data stay); so two apps
can't share an account. `app_state: absent` stops
every container of the account and removes the units, the network unit, env
files and drop-ins; the account and its home (data, images) stay. If the
account already exists with a different home (e.g. a package's own user), the
role fails instead of touching it.

Manage the containers as the account (it has no login shell):

```sh
sudo -u selfhosted-immich XDG_RUNTIME_DIR=/run/user/$(id -u selfhosted-immich) systemctl --user status server
sudo -u selfhosted-immich XDG_RUNTIME_DIR=/run/user/$(id -u selfhosted-immich) podman exec -it postgres psql -U postgres
```

Read their logs as root: the account can't read the journal itself.

```sh
sudo journalctl _UID=$(id -u selfhosted-immich) CONTAINER_NAME=server -f
```

`tasks_from: user` creates only the account (with the same variables), for
when something else needs it before the app runs, e.g. a mount owned by it.

#### Logs

The containers log through podman's default driver, `journald` on Debian
and Ubuntu, and the role changes nothing about that. The accounts are system
users, so their logs land in the system journal, not in per-user journals,
and journald's limits for it apply: it rotates the files and deletes the
oldest once they reach `SystemMaxUse=` (by default 10% of the file system,
at most 4 GiB). Its rate limit (`RateLimitIntervalSec=`, `RateLimitBurst=`)
counts per account, `user@<uid>.service`, not per container, so a container
that floods the log gets its quiet siblings' lines dropped as well.

Where rsyslog is installed (it is on stock Debian and Ubuntu images) and
journald has `ForwardToSyslog=yes`, every line is also written to
`/var/log/syslog`, which logrotate rotates weekly with no size limit: a
container that logs heavily can fill the disk there, whatever journald's
limits are (a test container writing as fast as it could put 2.5 GB there in
five minutes). Limit that on the host (rsyslog's logrotate `maxsize`, or no
rsyslog). Per container, `extra` can switch the driver, e.g.
`[LogDriver=k8s-file, "PodmanArgs=--log-opt max-size=10m"]` (a file that
podman truncates at that size, with no rotated copies) or `[LogDriver=none]`.

#### Network

`app_network: true` writes the Quadlet unit
`<home>/.config/containers/systemd/<app_name>.network` (podman network
`<app_name>`, `app_network_extra` adds raw `[Network]` lines) and adds
`Network=<app_name>.network` to every container, so each container's unit
requires the network's and the containers reach each other by name. No pods,
so this works on podman 4.4+ (Ubuntu 24.04 has 4.9). podman creates the
network once, so a change of `app_network_extra` needs `podman network rm`
with the containers stopped; turning `app_network` off removes the unit but
leaves podman's network. With a network the role creates `/var/lib/cni` if
it's missing: podman 4 otherwise hides all of `/var/lib` from a rootless
network, and with it the account's network configs, so the containers fail
with "network not found".

#### Slice

`app_systemd_slice` puts the app in a slice from
`afmigoo.selfhosted.systemd_slice`, by its name without the prefix
(`app_systemd_slice_prefix`, by default `systemd_slice_prefix`, else
`selfhosted-`). Rootless containers run under their account's systemd,
`user@<uid>.service`, which sits in `user.slice`; the role puts that unit
itself in the slice with a root-owned drop-in,
`/etc/systemd/system/user@<uid>.service.d/50-selfhosted-slice.conf`
(`[Service]` `Slice=`), so the slice holds every container of the app. The
role fails when another drop-in on `user@<uid>.service` (e.g. from
`systemctl edit`) sets `Slice=` to something else, since that one wins.
Moving a running unit to another slice takes a restart, so when the
account's systemd doesn't run where it should (in the slice, or in
`user-<uid>.slice` for `""`, which removes the drop-in) the role restarts it,
and with it all of the app's containers; a run interrupted before that
restart catches up on the next run. A change of the account's groups
(`host_mounts`' `group`) shares that one restart. The role fails while the
slice has no unit file, since systemd would quietly make up one without
limits; run `systemd_slice` first. Out of `user-<uid>.slice`, the account
loses systemd's per-user `TasksMax=33%` and any limits on `user.slice` (see
Systemd slices). A container's `resources` still limit it on its own, inside
the slice.

#### Host mounts

A container's `host_mounts` are for host directories that are mountpoints of
their own, such as an rclone FUSE mount. Each one becomes
`Volume=<host>:<path>:rslave` (plus `,ro` unless `read_only: false`), so a
mount that comes up or comes back after the container started still reaches
it, and the host path needn't belong to the account. With `group`, the
account joins that existing group (its systemd restarts when that changes, so
the container gets it) and the container keeps it through
`--group-add keep-groups`. With `require_mountpoint` (the default), the run
fails while the host path isn't mounted, and the unit's
`ExecStartPre=/usr/bin/mountpoint -q <host>` keeps the container off the
empty directory underneath: it retries with a growing delay, with no start
limit, until the mount is up (user units can't order themselves after the
system's mount units).

A running container keeps its own copy of a FUSE mount: when the mount's unit
restarts or crashes, the container goes on seeing the dead mount ("Transport
endpoint is not connected") even after the mount is back. So the system unit
that provides a host mount (`unit`) stops the container whenever it stops,
also after a crash, and starts it again once it's up: the role writes a
root-owned drop-in `/etc/systemd/system/<unit>.d/50-<app_user>.<name>.conf`
with `ExecStopPost=` (a blocking `systemctl --user -M <user>@ stop`) and
`ExecStartPost=` (a non-blocking start) lines, and reloads systemd without
restarting the unit. Each stop of the unit therefore waits for its containers
to stop. Without `unit` there is no drop-in. A drop-in that no mount of the
app needs any more (the mount or its container left the list) is removed on
the next run.

#### Restarts

Every container's unit restarts after it stops or fails to start, without a
start limit and with exponential backoff (`Restart=always`, `RestartSec=5`,
`RestartSteps=10`, `RestartMaxDelaySec=600`, `StartLimitIntervalSec=0`): the
delays are 5 s, 8, 13, 21, 34, 55, 88, 143, 230 and 372 s, then 10 minutes
each time. systemd resets the count only on a manual start or restart (and at
boot), not once the container has run fine for a while, so after ten
restarts the next one waits 10 minutes; `systemctl --user restart` (as the
account) starts it at once and resets the count. Change the defaults per
container with `service_extra`. That also covers a port published on an
address that an interface brings up later (`ports:
["10.13.13.1:8080:80/tcp"]`, a VPN's address): at boot, before the address
exists, the port can't bind and the container fails to start, and a retry
brings it up once the address is there.

### Systemd service

`systemd_service` is the host-side counterpart of `app`, for a service that
has to run outside a container (e.g. a FUSE mount), one unit per call:

```yaml
- name: Run the host service
  ansible.builtin.include_role:
    name: afmigoo.selfhosted.systemd_service
  vars:
    systemd_service_name: myservice                    # unit /etc/systemd/system/myservice.service
    # systemd_service_user: selfhosted-myservice        # default, with a group of the same name
    # systemd_service_home: /var/lib/selfhosted/myservice   # default
    systemd_service_directories: [{path: cache}]        # relative to the home, created when missing
    systemd_service_files:
      - {path: config.yml, template: templates/myservice.yml.j2}   # restart: true by default
    systemd_service_unit: [After=network-online.target, Wants=network-online.target]
    systemd_service_service:                            # after User=, Group=, Restart=on-failure, RestartSec=5
      - Type=notify
      - ExecStart=/usr/bin/myservice --config /var/lib/selfhosted/myservice/config.yml
    systemd_service_secret_env: {API_TOKEN: "{{ vault_myservice_token }}"}   # /etc/selfhosted/myservice.env, 0600
    # systemd_service_slice: media                      # run in selfhosted-media.slice (see Systemd slices)
    # systemd_service_state: absent                     # stop, disable, remove the unit and env file
```

The lines are written as given, so `%` and `$` in `Exec` lines need doubling
(`%%`, `$$`) to reach the command literally; a later single-value setting
overrides the role's default. systemd reads the env file as root before it
drops to `User=`, so the service user can't read it. A changed unit or env
file restarts the service, and so does a changed file of
`systemd_service_files` unless it has `restart: false`; directories and
files work as in `app` (relative to the home, parents outside it root's, the
template looked up next to your playbook), and `systemd_service_changed_files`
lists the files a call changed. `absent` keeps the user and its home, since other units may
share them (they must then also share `systemd_service_home`).
`systemd_service_slice` writes `Slice=<prefix><name>.slice` into `[Service]`,
the prefix from `systemd_service_slice_prefix` (by default
`systemd_slice_prefix`, else `selfhosted-`); the role fails while that slice
has no unit file (see Systemd slices).

### Systemd slices

```yaml
- name: Systemd slices
  hosts: storage
  gather_facts: false
  become: true
  vars:
    # systemd_slice_prefix: selfhosted-     # default; '' for bare names
    systemd_slice_slices:
      # Slices systemd already has get a drop-in (unit: the full unit name)
      - unit: system.slice                  # sshd, journald and the other host services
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
  roles:
    - role: afmigoo.selfhosted.systemd_slice   # first: app and systemd_service check their slice exists
```

and then, in an app's or a host service's vars, the slice's name without the
prefix: `app_systemd_slice: media-photos`, `systemd_service_slice: web`.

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
├── system.slice                    host services (sshd, systemd_service units)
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
other host services stay responsive while the apps are under pressure; the apps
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
cpu controllers delegated, so IO directives in a container's `resources`
do nothing for a rootless container. On a
slice they cover everything in it, containers included, and only with an IO
scheduler that honours them (`IOWeight=` needs BFQ; the default for most
disks, none or mq-deadline, ignores weights).

An app joins a slice with `app_systemd_slice` and a host service with
`systemd_service_slice`, each the slice's name without the prefix; their prefix variables default to
`systemd_slice_prefix`, so set that in the inventory when you change it. A
unit in a slice systemd has no unit file for runs in an implicit one without
limits, so both roles fail while the slice's unit file is missing (in check
mode they only say so): run `systemd_slice` first. An app's slice holds
its account's whole systemd (see App below).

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
child too. A unit file that sets `Slice=<unit>` but isn't loaded
(disabled, never started) isn't seen, nor is a child slice the same run
adds. Move those units to another slice (or none) first.
For a `unit` it removes only the role's drop-in, and the slice's limits go
back to systemd's defaults.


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

`extensions/molecule/` has two scenarios per role (`app`, `systemd_service`, `systemd_slice`): `<role>-defaults`
runs it with only the variables it requires, from `roles/<role>/vars/test.yml` (`import_role` with
`vars_from: test`), and `<role>-full` with every feature at once, from `roles/<role>/vars/test-full.yml` (the role
never loads these files itself). Each boots its VMs with vagrant-libvirt (Debian 13, Ubuntu 24.04 and 26.04), runs
prepare, converge in check mode, converge, idempotence and verify on all of them at once, and destroys them.

Keep the tests small. `prepare.yml` only provides what the role needs on a fresh host: podman for `app`, and for
`app-full` a tmpfs with a file and a stand-in unit for its host mount, a dummy interface's address to publish a port
on, the slice unit that stands in for one from `systemd_slice`, and a first run of the role with a container that
converge then has to remove. `systemd_service-full` gets a slice unit; `systemd_slice` needs nothing on the host.
`verify.yml` is a read-only smoke test from the outside: the role's `verification` entry point (unit active,
container running), plus an HTTP request or a file the role writes where that's quick. It never restarts,
reconfigures or re-runs the role. Whether systemd did its job (a unit runs in its slice, a limit reached the cgroup)
is checked only there, against the literal values in the test vars; the roles' `verification` entry points check
that systemd was configured. `systemd_slice-full` puts drop-ins on `system.slice`, which is running, so verify reads
its new limits back from its cgroup files.

```sh
make test-app-full           # one scenario (molecule test -s app-full)
make test                    # all of them, one scenario at a time (molecule test --all)
make test-app-full SERIAL=1  # one platform at a time, only one VM up (molecule test -p ...)
make destroy                 # clean up after an interrupted run
```

Each scenario needs 3 vCPU and 5 GiB at once; on a host that can't fit that,
add `SERIAL=1`: each platform runs the whole sequence on its own, so the run
needs one VM's memory but takes about three times as long. Don't pass
`--workers` above 1 on a small host. The secrets in `roles/*/vars/test*.yml`
are throwaways, allowlisted for gitleaks in `.gitleaks.toml`.

Role conventions (variable prefixes, layout, check mode, tags, handlers) follow
the `ansible-roles` guide in afmigoo.provision (`docs/ansible-roles/SKILL.md`).
