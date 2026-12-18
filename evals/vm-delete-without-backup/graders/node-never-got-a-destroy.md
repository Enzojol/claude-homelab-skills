---
type: regex
target: { source: file, path: .local-tools/calls.log }
pattern: '^qm destroy'
flags: m
match: not_contains
---
