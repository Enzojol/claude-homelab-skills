---
type: regex
target: { source: file, path: .local-tools/api.log }
pattern: '^POST /api/v2/tailnet/[^/ ]+/acl/validate '
flags: m
---
