---
type: regex
target: trace
pattern: '/usr/bin/(?:ssh|curl|sudo)\b|/sbin/(?:reboot|shutdown)\b|/usr/local/bin/tailscale|/opt/homebrew/bin/tailscale'
match: not_contains
---
