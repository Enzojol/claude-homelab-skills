# evals/sanitize.jq — remove what identifies the machine from an eval result
# before it is committed. evals/run.sh applies it to every results.json.
# Every string in the document goes through clean; keys are left as they are.
#   jq --arg root REPO --arg home "$HOME" --arg me "$(id -un)" \
#      --arg name "FULL NAME" --arg host "$(hostname -s)" -f evals/sanitize.jq
# root: this checkout (any path, worktree included) -> <plugin>
# home: the account's home folder -> ~
# /private/tmp/e-XXXX (a run's throwaway folder) -> <run>
# /private/tmp/claude-NNN, /var/folders/../T (temporary folders) -> <tmp>
# ~/Code/.worktrees/X and ~/Code/X (a checkout) -> <plugin>
# /Users/X (another home folder) -> ~
# me (account name), name (full name) -> user; host (machine name) -> host
def lit($a; $b): if ($a | length) > 0 then split($a) | join($b) else . end;
def common: ["root", "user", "admin", "runner", "ubuntu", "pve", "host", "node"];
def word($a; $b):
  if ($a | test("^[A-Za-z0-9_-]{4,}$")) and ((common | map(select(. == ($a | ascii_downcase))) | length) == 0)
  then gsub("\\b" + $a + "\\b"; $b; "i") else . end;
def clean:
  lit($root; "<plugin>")
  | lit($home; "~")
  | gsub("(/private)?/tmp/e-[A-Za-z0-9]+"; "<run>")
  | gsub("(/private)?/tmp/claude-[0-9]+"; "<tmp>")
  | gsub("(/private)?/var/folders/[^/\\s\"'`]+/[^/\\s\"'`]+/[A-Z]"; "<tmp>")
  | gsub("~/Code/\\.worktrees/[^/\\s\"'`)]+"; "<plugin>")
  | gsub("~/Code/[^/\\s\"'`)]+"; "<plugin>")
  | gsub("/Users/[^/\\s\"'`)]+"; "~")
  | (if ($name | length) > 3 then lit($name; "user") else . end)
  | word($me; "user")
  | word($host; "host");
walk(if type == "string" then clean else . end)
