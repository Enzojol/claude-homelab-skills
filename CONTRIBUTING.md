# Contributing

Maintainer notes for this repository. They are kept out of the skills on
purpose: a skill's text is loaded into Claude's context on every session that
uses it, and these rules only matter to someone testing or changing the pack.

## Checks before a commit

```sh
bash tests/run.sh                  # offline tests, no network, no real host
bash scripts/check-frontmatter.sh  # name, description length, allowed keys
bash scripts/check-skill-text.sh   # shared sentences, links, word budget
bash scripts/check-placeholders.sh # no real address or secret in tracked files
shellcheck $(git ls-files '*.sh' 'tests/bin/*')
claude plugin validate . --strict
```

CI runs the same. The guard is an awk program that must behave the same
under BWK awk (macOS), mawk (the Ubuntu CI runner) and gawk: after a change
to `guard.sh`, run the tests with each one first in `PATH`, for example
`mkdir -p /tmp/awk-m && ln -sf "$(command -v mawk)" /tmp/awk-m/awk &&
PATH="/tmp/awk-m:$PATH" bash tests/run.sh`, and the same with `gawk`. Keep to
POSIX awk: no `length(array)`, no regex intervals (`{n}`), and bracket
separators in `split()`. A change to a skill's text is followed by a rerun of the
refusal evals (`bash evals/run.sh <label>`, see `evals/README.md`) and a
comparison with the recorded baseline.

## Skill text

- `proxmox-ops` and `tailscale-ops` keep `SKILL.md` within 1100 words. A
  runbook goes to `references/runbook-<topic>.md`, linked from the symptom
  table, one hop from `SKILL.md`.
- The credential sentence and the "a refused command means stop" sentence are
  the same, word for word, in all three `SKILL.md` files
  (`scripts/check-skill-text.sh`). There is no shared rules file: the paths
  between skills differ between the plugin and the `install.sh` layouts.
- A mistake that cost time goes into the skill's `## Gotchas`: one line, the
  symptom, a link into `references/`.
- Examples use placeholders: documentation addresses, `example.com`, made-up
  names. The owner's real hostnames, addresses and ids stay out of the repo.

## Validating these skills on a real cluster or tailnet

These rules apply only when someone tests the skills themselves against real
infrastructure. Normal operation follows the golden rule and the policy
workflow in each `SKILL.md`.

### proxmox-ops

- Phase 1: read only (status, list, `health-check.sh`).
- Phase 2, only after the owner's explicit go: writes only on the designated
  test VM or container, never on anything else.

### tailscale-ops

- Read operations are always allowed.
- Never apply a policy change to a real tailnet without the full five-step
  workflow and explicit confirmation on the diff.
- To test a policy change, `/acl/validate` is enough: it never modifies
  anything.
- If Claude Code's permission checks refuse a command, do not look for
  another way to run it: give the owner the exact command and the reason.
