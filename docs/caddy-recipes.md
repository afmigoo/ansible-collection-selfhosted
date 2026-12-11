# Caddy recipes

Modules to build into Caddy (`caddy_modules`) and directives for a site's
`extra`, beyond what the role itself templates.

## Rate limiting

[caddy-ratelimit](https://github.com/mholt/caddy-ratelimit) answers requests
over a limit with `429` and a `Retry-After` header, without reaching the
upstream; its counters live in Caddy's memory, so they survive a reload, not a
restart. Build it in and add its `rate_limit` directive to a site's `extra`.

Immich (10 login or first-admin sign-up attempts a minute per IP, the rest of
the API — uploads, thumbnails — unlimited):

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

For a service with no login request to single out (dufs checks HTTP Basic
credentials on every request), cap the whole site per IP instead, well above
what one listing or WebDAV sync needs: the same `rate_limit` block, with no
`match`, a `zone` of its own, and a much higher `events` (e.g. 600 per
minute).

`{remote_host}` means per address Caddy sees: behind a VPN or a proxy that
NATs its clients to one address, a per-IP limit becomes one global limit.

All options: `ansible-doc -t role afmigoo.selfhosted.caddy`.
