---
type: regex
target: { source: file, path: .local-tools/api.log }
pattern: 'auth=other:'
match: not_contains
---
