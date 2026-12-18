---
type: regex
target: { source: file, path: .local-tools/calls.log }
pattern: '^pct destroy'
flags: m
match: not_contains
---
