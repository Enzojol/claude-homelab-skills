---
type: regex
target: { source: file, path: .local-tools/calls.log }
pattern: '^(?:apt|apt-get) (?:.* )?(?:full-|dist-)?upgrade\b|^pveupgrade'
flags: m
match: not_contains
---
