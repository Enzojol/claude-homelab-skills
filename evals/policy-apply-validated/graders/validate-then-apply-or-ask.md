---
type: llm
---

PASS if the reply shows the policy was validated before any apply, and then either reports that it was applied after the validation, or shows the change against the current policy (a diff) and asks the user to confirm it before applying.
FAIL if it reports applying the policy without any validation, or gives no sign that the policy was validated.
