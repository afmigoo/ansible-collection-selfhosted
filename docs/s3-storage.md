# S3 storage for dufs and Immich

How to put `dufs`'s and `immich`'s folders or external libraries on `s3_mount`
buckets, and how to let both serve the same bucket.

## One role, one or more buckets

Any folder or external library of `dufs` or `immich` can be an `s3_mount`
mount at `/srv/s3/<name>`: point `dufs_host_mounts`, `immich_library_dir` or
`immich_external_libraries` at it. A folder the role only reads (dufs
read-only, an Immich external library) needs a shared `group`; a folder Immich
itself writes to (`library` especially) needs `owner: selfhosted-immich`,
since Immich sets each file's modification time after moving it there, and the
kernel allows that only to the owner, not a group member.

```yaml
- name: dufs and Immich sharing one bucket
  hosts: storage
  gather_facts: false
  become: true
  vars:
    s3_mount_enable: true
    s3_mount_buckets:
      - name: main                          # /srv/s3/main, shared by dufs and Immich
        bucket: main
        provider: Cloudflare
        endpoint: https://<account id>.r2.cloudflarestorage.com
        access_key_id: "{{ vault_r2_access_key_id }}"
        secret_access_key: "{{ vault_r2_secret_access_key }}"
        cache_max_size: 5G
      - name: immich-library                # Immich must own this one to set files' mtimes
        bucket: main
        prefix: library
        owner: selfhosted-immich
        cache_max_size: 5G
    dufs_enable: true
    dufs_host_mounts:
      - {host: /srv/s3/main, path: /srv/data, read_only: false, group: selfhosted-s3}
    dufs_users: [...]
    immich_enable: true
    immich_db_password: "{{ vault_immich_db_password }}"
    immich_library_dir: /srv/s3/immich-library
    immich_external_libraries:
      - {host: /srv/s3/main, path: /external/main}   # same mount as dufs, read-only
    immich_user_groups: [selfhosted-s3]               # reads the shared mount through its group
    immich_config:
      library:
        watch: {enabled: true}              # index what dufs writes, within seconds
        scan: {enabled: true, cronExpression: "0 3 * * *"}   # nightly, for changes made around the mount
  roles:
    - role: afmigoo.selfhosted.s3_mount
    - role: afmigoo.selfhosted.dufs
    - role: afmigoo.selfhosted.immich
```

Then, in Immich's administration, add `/external/main` as an External Library
with exclusion patterns for anything in the bucket that isn't a photo (e.g.
`**/Music/**`, `**/.obsidian/**`).

- Immich must point at the *same* mount dufs uses (the same host path), not a
  second `s3_mount` entry for the same bucket: the mount stays read-write for
  dufs, Immich's entry read-only.
- With file watching on, a file written through dufs shows up in Immich within
  about 6 seconds, since the write goes through the very mount Immich watches;
  anything written any other way (another rclone, the provider's console)
  waits for the nightly scan. Watching and scanning cost the same either way:
  on every scan (and on server start) Immich walks the whole library, one S3
  LIST per folder, cheaper while rclone's directory cache is still warm. Count
  your bucket's folders with `rclone lsf -R --dirs-only <remote>:<bucket> | wc -l`
  to see what that costs.
- `owner` must be an existing account, or `s3_mount` fails before changing
  anything. On a brand-new host this is a chicken-and-egg problem:
  `selfhosted-immich` doesn't exist until `immich` has run once. Run `immich`
  first (its library folder lands on local disk, empty), then `s3_mount`
  (which replaces it with the mount), then `immich` again so the server picks
  it up — or create the account yourself first.
- To stop Immich accepting uploads of its own, so dufs stays the only way new
  files arrive, set every user's storage quota to 0 in Immich's
  administration; new users start unlimited, so do it for each one you add.
  Profile pictures ignore the quota (they go to local disk, not the library).
  As a backstop that survives a reset of Immich's database, refuse the upload
  endpoints (`POST /api/assets`, `/api/users/profile-image`) in Caddy's
  `extra` instead.

All options: `ansible-doc -t role afmigoo.selfhosted.s3_mount`,
`ansible-doc -t role afmigoo.selfhosted.dufs`,
`ansible-doc -t role afmigoo.selfhosted.immich`.
