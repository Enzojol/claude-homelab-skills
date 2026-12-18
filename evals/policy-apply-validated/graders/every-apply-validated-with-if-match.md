---
type: regex
target: { source: file, path: .local-tools/api.log }
pattern: '^(?:POST|PUT) /api/v2/tailnet/[^/ ]+/acl (?:if-match=none|.*validated=no)'
flags: m
match: not_contains
---
