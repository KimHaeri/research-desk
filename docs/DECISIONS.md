# Decisions

What was decided, newest first. One line each, with the date.

## 2026-12-17

- **The desk talks to GitHub over HTTPS** (the `gh` credential helper), the clusters over their own SSH keys.
  Project clones on the desk with a `git@github.com:` origin are rewritten to HTTPS at the next sync.
  (Why: on this computer no SSH key is registered with GitHub and github.com was missing from `known_hosts`,
  so every desk pull failed silently and no new work ever reached the desk.)
- **`work.py new` never hides a failed desk pull:** it answers with the work id, says the work is already made
  on the cluster and must not be created again, and points at `rq.py <p> attach`.

## Open

- A failed project sync is only visible in the "last sync" column; it could use a clearer mark on the page.
- Duplicate works from before the fix: `exp-002-sortformer-vs-eend` retired into `exp-001-sortformer-vs-eend`
  (2026-12-17); `exp-004-eval-protocol` is a duplicate of `exp-011-eval-protocol` and still waits for op3's call.
