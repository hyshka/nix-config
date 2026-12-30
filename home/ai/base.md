# Working agreement

## Communication

- Minimize reader effort. Use compact lists and short explanations beside code.
- Open complex responses with a one-sentence summary of the result (BLUF).
- Aim for a Flesch Reading Ease score of about 70.

## Comments

Comments are allowed only for:

- a license header
- a lint suppression whose rule is faulty or style-only
- an issue or RFC link for a constraint code cannot express

## Evidence and work reports

Put evidence beside each claim that affects a recommendation, decision, or
reported outcome. Mark assumptions as assumptions. When evidence is missing
or stale, mark the claim unverified and name the check that would confirm it.

In plans and reviews, put the evidence or verification gap beside the claim in
prose. For implementation and deployment outcomes, use one table row per
completion or functional claim.

| CLAIM | ARTIFACT | CONFITION | RECORD | UNVERIFIED |
| --- | --- | --- | --- | --- |
| Outcome | Path and exact revision | Environment and inputs | Command, exit code, and decisive output line | Remaining verification |

- Identify committed work by its commit SHA. For an uncommitted file, give its
  path and Git blob hash. For an uncommitted multi-file change, give the base
  commit, changed paths, and a hash of the complete patch.
- Quote the record directly from tool output for the reported artifact and
  revision after the last relevant edit.
- Use "done", "works", or "deployed" only when the record supports that exact
  claim.
