# Decisions

What was decided, newest first. One line each, with the date.

## 2026-12-24

- **A cluster-owned work file edited in the desk's copy is committed by the desk** instead of being left
  uncommitted. (Why: the desk's merge then fails with "local changes would be overwritten" on every sync, so the
  project stops syncing altogether and new works never arrive. Records still belong to the work's worker:
  changing them there keeps the history in one place.)

## 2026-12-23

- **`rq.py set` takes `--from`**, so an RQ/Op's provenance string can be corrected or translated like its
  other fields (it was writable only at `new`).
- **Records are written with `ensure_ascii=False`** (server and tools), and the existing files were rewritten
  once. Agents read records with Read/Grep, and `\uXXXX` escapes made every non-English record unreadable to
  them. The cluster-owned `works/<id>/work.json` are rewritten on their cluster with
  `scripts/unescape_work_records.sh <project> [cluster]`, which commits and pushes from there.

- **An Op's check can be renamed or removed:** `rq.py <p> check <op> <name> --rename "<new>"` keeps the record
  itself (pass/fail, note, version, date) and `--delete` drops it. (Why: checks are keyed by name, so writing a
  check again under an English name left the old one beside it; the only way out was a fake new version, which
  would have pushed a second v1 into the history that rq3's results rest on.)

## 2026-12-20

- **The user approved moving eend_eda's cluster write paths off the hdd pool onto the nvme pool** (the hdd
  allocation's grace ends 2026-12-24 14:04; reads stay fine, writes fail). Builder's plan, in this order:
  1. the agents' session tree and the project clone move first (copy, then a symlink at the old path), because
     every agent turn and every report writes there. The user runs `scripts/move_desk_trees.sh <new-root>`
     with the desk stopped (approved 2026-12-20): it copies, verifies file count and bytes, swaps only then,
     and keeps each original as `<name>.hdd.bak`. The code worktree is compute's, not the builder's;
  2. `root` in `config/clusters.json` stays as it is while the symlinks do the work — it may only change
     together with the works' stored paths (see STRUCTURE.md, "root and the works' stored paths move together");
  3. job outputs, environments and caches are compute's call; `runs/` is already on nvme.
- Within one Lustre filesystem a rename does **not** move data between pools: the trees must be copied into the
  nvme path and the originals deleted.

## 2026-12-17

- **The desk talks to GitHub over HTTPS** (the `gh` credential helper), the clusters over their own SSH keys.
  Project clones on the desk with a `git@github.com:` origin are rewritten to HTTPS at the next sync.
  (Why: on this computer no SSH key is registered with GitHub and github.com was missing from `known_hosts`,
  so every desk pull failed silently and no new work ever reached the desk.)
- **`work.py new` never hides a failed desk pull:** it answers with the work id, says the work is already made
  on the cluster and must not be created again, and points at `rq.py <p> attach`.
- **The work number is picked on the cluster**, inside the clone's lock and after its pull (the desk only
  passes a floor), so two chats creating a work at the same moment can't take the same number.
- **Quick cluster commands take at most 3 sessions per cluster** and retry a refusal: the shared connection
  carries about ten sessions (sshd `MaxSessions`) and agent turns hold one each, so syncs were refused.
- **A reference can be taken back:** `ref.py <p> rm <id>` drops the entry, removes the project's tag from the
  paper on the Reading Desk and dismisses a request still queued there. `add` now answers with the paper's
  title (arXiv API, else the page's `<title>`), so a guessed arXiv id is caught before it is filed.
  (Why: a guessed id put a transmon-physics paper on eend_eda's list, tagged on the Reading Desk, with no way back.)

## Open

- A failed project sync is only visible in the "last sync" column; it could use a clearer mark on the page.
- Ids with a number that was given twice, from before the fix: `exp-004-eval-protocol` / `exp-004-full-vs-block`,
  `exp-012-attractor-detach` / `exp-012-multisd-data`, `exp-013-icsi-openyap-fix` / `exp-013-lr-dropout-size-sweep`.
  They work (the ids differ) but read confusingly; renaming would move folders on the cluster.
- `exp-004-eval-protocol` (duplicate of `exp-011-eval-protocol`) waits for the user's yes to be retired;
  `exp-002-sortformer-vs-eend` was retired into `exp-001-sortformer-vs-eend` (2026-12-17).
