#!/usr/bin/env bash
# Rewrite a project clone's works/<id>/work.json without \uXXXX escapes, then commit and push from the
# cluster (the cluster owns those files). The desk pulls them on its next sync. JSON means the same either
# way; this only makes the records readable to the agents and to git diffs.
#
#   bash scripts/unescape_work_records.sh <project> [cluster]     # cluster: delta by default
#
# The desk may keep running: the remote script takes the clone's .git/desk.lock, the same lock the app's
# own syncs take, so the two never overlap. Each file is parsed before anything is written, and a file
# without escapes is left untouched. Needs the cluster's shared connection to be up (log in first).
# Nothing to undo: if a run is interrupted, run it again.
set -u

APP="$(cd "$(dirname "$0")/.." && pwd)"
PROJ="${1:-}"
CID="${2:-delta}"
[ -n "$PROJ" ] || { sed -n '2,12p' "$0"; exit 2; }

read -r HOST CLONE <<EOF
$(python3 - "$APP" "$CID" "$PROJ" <<'PY'
import json, sys
c = (json.load(open(sys.argv[1] + "/config/clusters.json"))["clusters"].get(sys.argv[2]) or {})
root = c.get("root", "")
print(c.get("host", ""), f"{root}/projects/{sys.argv[3]}" if root else "")
PY
)
EOF
[ -n "${HOST:-}" ] && [ -n "${CLONE:-}" ] || { echo "no host/root for cluster '$CID' in config/clusters.json"; exit 2; }
echo "$CID ($HOST): $CLONE"

ssh -o BatchMode=yes "$HOST" "CLONE=$(printf %q "$CLONE") bash -s" <<'REMOTE'
set -u
cd "$CLONE" || { echo "no clone at $CLONE"; exit 3; }
exec 9>.git/desk.lock
flock -w 120 9 || { echo "another sync holds the clone lock; try again in a minute"; exit 7; }
export GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND='ssh -o BatchMode=yes'
git pull -q --no-rebase --no-edit || { echo "pull failed"; exit 5; }

python3 - <<'PY'
import json, glob, os
# The file is read whole, parsed, written to a temp file and checked against what was parsed before it
# replaces the original. Never open the file for writing in the same expression that reads it: Python
# truncates it before the read runs, and the record is gone.
changed = []
for f in sorted(glob.glob('works/*/work.json')):
    raw = open(f, encoding='utf-8').read()
    if '\\u' not in raw:
        continue
    d = json.loads(raw)
    tmp = f + '.unesc.tmp'
    with open(tmp, 'w', encoding='utf-8') as fh:
        json.dump(d, fh, indent=1, ensure_ascii=False)
    if json.load(open(tmp, encoding='utf-8')) != d:
        os.remove(tmp)
        raise SystemExit(f"{f}: the rewrite does not match the original, nothing replaced")
    os.replace(tmp, f)
    changed.append(f)
print(f"rewritten: {len(changed)}")
for f in changed:
    print("   ", f)
PY

git add -f -- works/*/work.json
if ! git diff --cached --quiet; then
  git commit -q -m "Records: work.json without \\uXXXX escapes" || exit 4
  echo "committed"
fi
git pull -q --no-rebase --no-edit || { echo "pull after the commit failed"; exit 5; }
if [ "$(git rev-list --count @{u}..HEAD)" != 0 ]; then
  git push -q || { echo "push failed"; exit 6; }
  echo "pushed"
fi
echo "HEAD $(git rev-parse --short HEAD)"
REMOTE
rc=$?
[ $rc -eq 0 ] && echo "The desk pulls this within a couple of minutes." || echo "Stopped (exit $rc); run it again once the cause is cleared."
exit $rc
