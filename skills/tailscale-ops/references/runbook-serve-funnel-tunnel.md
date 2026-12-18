# Decision matrix: serve vs funnel vs Cloudflare Tunnel

Part of tailscale-ops. Reads are free. A policy change follows the policy workflow and the anti-lockout rule in SKILL.md.

| Criterion | `tailscale serve` | `tailscale funnel` | Cloudflare Tunnel |
|---|---|---|---|
| Audience | tailnet only | public internet | public internet |
| Auth built in | tailnet identity | none (public) | Cloudflare Access optional |
| WAF / caching / DDoS | n/a (private) | none | yes |
| Custom domain | no (`ts.net`) | no (`ts.net`) | yes |
| Ports | any | 443, 8443, 10000 only | any (via tunnel) |
| Setup cost | one command | one command + DNS wait (~10 min) | cloudflared install + CF account |

Concrete rules:
- Internal dashboard, another tailnet user needs it → **serve**.
- Quick public demo, webhook receiver, short-lived share → **funnel**.
- Production public site, needs custom domain, caching, WAF, or
  protection from scrapers → **Cloudflare Tunnel**.
- Never funnel an unauthenticated admin UI (Proxmox, router, NAS). If it
  must be public, put Cloudflare Access or authentication in front.
- On Linux and the open-source macOS client, serving a file, a directory or
  a Unix socket with serve or funnel needs root (`sudo`); forwarding to a
  local port does not.
- A Cloudflare Tunnel hostname answering HTTP 530 with error 1033 means no
  healthy `cloudflared` is connected (the machine or container running it is
  down), not that the app behind it failed.

Details and full CLI syntax: `serve-funnel.md`.
