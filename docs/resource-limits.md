# Resource-limit profiles

A worked example of sizing `systemd_slice` entries for a host that runs app
containers next to its own services (sshd, `s3_mount`), and the slice
hierarchy that `afmigoo.selfhosted.systemd_slice`, `container` and
`systemd_service` share.

```
-.slice
├── system.slice                    host services (sshd, s3_mount, systemd_service units)
├── user.slice                      logins, and rootless containers without a slice
└── selfhosted.slice                made up by systemd; no limits until an entry gives it some
    ├── selfhosted-media.slice
    │   └── selfhosted-media-photos.slice
    └── selfhosted-web.slice
```

```yaml
systemd_slice_slices:
  - unit: system.slice
    resources: {CPUWeight: 400, MemoryLow: 512M}
  - unit: user.slice
    resources: {MemoryHigh: 2G, MemoryMax: 3G}
  - unit: selfhosted.slice
    resources: {MemoryHigh: 10G, MemoryMax: 12G, TasksMax: 4096}
  - name: media
    resources: {MemoryMax: 6G, IOWeight: 50}
  - name: media-photos
    resources: {MemoryMax: 4G}
  - name: web
    resources: {MemoryMax: 1G}
```

- `system.slice` gets more CPU than its siblings when the CPU is busy
  (`CPUWeight=400`, the default is 100) and keeps 512 MiB the kernel reclaims
  only when nothing else is left (`MemoryLow=`), so sshd and the S3 mounts
  stay responsive while the apps are under pressure. Weights only share a busy
  CPU, they never idle it, which is why the profile has no `CPUQuota=`.
- The apps together are throttled above 10 GiB and killed above 12 GiB
  (`selfhosted.slice`); each child slice has its own cap below that. cgroup v2
  caps a child's effective `MemoryLow=` (and `MemoryMin=`) at its parent's, so
  protection given to a child slice counts only once the parent has at least
  as much.
- Give the parent of your app slices a `TasksMax=` too (`selfhosted.slice`
  above: 4096), against a fork bomb in one container taking the host's task
  limit: containers in a slice of their own are limited only by that slice and
  its parents, not by `user.slice`'s.
- Rootless containers outside a slice of their own run in `user.slice`, so
  limits there cover them and logins together (the profile caps both at
  3 GiB).
- `IOWeight=` and the other IO directives work only on slices and
  `systemd_service` units (not inside a rootless container's own
  `container_resources`), and only with an IO scheduler that honours them
  (BFQ; most disks default to none or mq-deadline, which ignore weights).

All options: `ansible-doc -t role afmigoo.selfhosted.systemd_slice`.
