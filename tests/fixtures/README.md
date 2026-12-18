# Test fixtures

Hand-written answers for the fake `curl` in `tests/bin/curl`. None of them was
recorded from a real host or tailnet, and nothing in them is real: names are
placeholders and addresses come from the documentation ranges (RFC 5737).

Each JSON file carries an `_imitates` key naming the API it imitates:

- `pve-*` directories imitate the Proxmox VE 9.x `/api2/json` response shape.
- `ts-*` directories imitate the Tailscale API v2 response shape.
- `ts-valid/*acl_validate.json` is empty on purpose: a successful policy
  validation answers HTTP 200 with an empty body, and an empty file cannot
  carry a key.

A scenario is a list of directories in `FAKE_FIXTURE_DIRS` (first match wins),
so `pve-base` plus one overlay directory gives one deviation from a healthy
host. File names are the request path with every character outside
`[A-Za-z0-9-]` turned into `_`; `<name>@<query-key>.json` answers a request
whose query string holds that key; `<name>.code` sets the HTTP status.
`@NOW-<seconds>@` in a body becomes the current epoch time minus that many
seconds.

When the upstream API changes shape, update the fixture and its `_imitates`
note in the same commit.

`refs-up/` holds markdown bodies (`.md`) that stand in for the upstream
documentation pages of `scripts/refresh-refs.sh`: `ref_a_md.md` answers
`https://docs.example.com/ref/a.md`.
