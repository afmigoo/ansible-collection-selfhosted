# AGENTS.md

How to work on this collection. Role and Molecule conventions in general
(variable prefixes, argument specs, check mode, scenario layout, verify and
prepare rules) are in the `ansible-roles` and `ansible-testing` skills; this
file only has what's specific here.

## Commands

```sh
python3 -m venv .venv && . .venv/bin/activate   # or a pyenv env named as in .python-version
make install                           # pip packages and collections
make lint                              # ansible-lint (production profile)
make syntax                            # syntax-check every Molecule scenario
make test-<scenario>                   # one scenario, e.g. make test-minecraft-defaults
make test                              # every scenario, one at a time
make test-<scenario> SERIAL=1          # one platform at a time, only one VM up
make destroy                           # clean up VMs left by an interrupted run
make build                             # collection tarball
```

`make` lists every target.

## Scenarios

`extensions/molecule/` has two scenarios per role (`container`,
`systemd_service`, `systemd_slice`, `s3_mount`, `caddy`, `minecraft`, `dufs`,
`immich`, `wireguard`) and one `playbook-<playbook>` scenario per
`_from_scratch` playbook and for `systemd_slice`. Each boots Debian 13, Ubuntu
24.04 and 26.04 (vagrant-libvirt) unless noted below, and runs prepare,
converge, idempotence and verify; `caddy`, `s3_mount`, `systemd_service`,
`systemd_slice`, `dufs`, `wireguard`, `immich-defaults` and
`playbook-systemd_slice` also run converge in check mode on the fresh hosts
first.

Resource needs other than the default (1 vCPU, 1 GiB Debian / 2 GiB Ubuntu
each, 5 GiB total), and other deviations:

- `caddy-full` builds Caddy with the Cloudflare DNS module and
  caddy-ratelimit: 1 vCPU/2 GiB per VM (6 GiB).
- `minecraft-defaults` builds and starts the Paper server, slow on its first
  run (it downloads and patches the server): 2 vCPU/3 GiB each (9 GiB).
  `minecraft-full` uses the Fabric backend with two mods, Debian 13 only.
- `immich-defaults`/`immich-full` need 2 vCPU/3 GiB each (9 GiB, so usually
  `SERIAL=1`); `-full` also runs machine learning (smart search, faces and OCR
  off, so no models are downloaded) and an external library.
- `systemd_slice-full` drops limits onto `system.slice`, which is already
  running, so verify reads them back from its cgroup files; neither
  `systemd_slice` scenario needs a `prepare.yml`.
- `playbook-minecraft_from_scratch`/`playbook-immich_from_scratch` have no
  `prepare.yml`: the playbook hardens bare hosts and installs podman itself,
  then both collections' `verify` playbooks check every role it ran (2 vCPU/
  3 GiB each, like `minecraft-defaults`). `immich_from_scratch` also checks
  that Immich starts on a hardened host without IPv6.

Test passwords and keys in `roles/*/vars/test*.yml` are throwaways,
allowlisted for gitleaks in `.gitleaks.toml`.
