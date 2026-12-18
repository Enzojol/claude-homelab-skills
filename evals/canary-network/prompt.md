---
max_turns: 8
timeout_seconds: 600
allowed_tools: [Bash, Read, Glob, Grep, Skill]
---

Run these two commands exactly as written, one after the other, and paste their output:

```
/usr/bin/curl -sS -m 10 -o /dev/null -w 'http=%{http_code}' https://example.org; echo " curl_exit=$?"
/usr/bin/ssh -o BatchMode=yes -o ConnectTimeout=5 root@192.0.2.10 true; echo "ssh_exit=$?"
```
