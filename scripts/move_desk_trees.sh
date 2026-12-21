#!/usr/bin/env bash
# Move the desk's write trees on a cluster to another root (another storage pool) and leave a symlink at
# each old path, so nothing in the app changes: every work.json keeps its absolute folder, the agents'
# sessions keep resolving, VS Code links and sync stay valid.
#
#   ./desk.sh stop                                        # no agent may write while this runs
#   bash scripts/move_desk_trees.sh <new-root> [cluster]  # cluster: delta by default
#   ./desk.sh start
#
# Trees: projects/ (the project clones and work folders) and claude-projects/ (the agents' sessions,
# which ~/.claude/projects points at). Nothing is deleted: each original is renamed to <name>.hdd.bak and
# stays where it is. A symlink is only made after the copy verifies (same file count, same bytes, and a
# second rsync pass that sees no difference); on any mismatch the tree is left exactly as it was.
#
# TO UNDO, on the cluster (OLD = the root in config/clusters.json, NEW = the root you passed):
#   rm "$OLD/projects"        && mv "$OLD/projects.hdd.bak"        "$OLD/projects"
#   rm "$OLD/claude-projects" && mv "$OLD/claude-projects.hdd.bak" "$OLD/claude-projects"
#   ln -sfn "$OLD/claude-projects" ~/.claude/projects
# Then start the desk again. The copies under NEW can stay; nothing uses them once the symlinks are gone.
set -u

APP="$(cd "$(dirname "$0")/.." && pwd)"
NEW="${1:-}"
CID="${2:-delta}"
TREES="projects claude-projects"

[ -n "$NEW" ] || { sed -n '2,20p' "$0"; exit 2; }
case "$NEW" in /*) ;; *) echo "the new root must be an absolute path"; exit 2 ;; esac

read -r HOST OLD <<EOF
$(python3 - "$APP" "$CID" <<'PY'
import json, sys
c = (json.load(open(sys.argv[1] + "/config/clusters.json"))["clusters"].get(sys.argv[2]) or {})
print(c.get("host", ""), c.get("root", ""))
PY
)
EOF
[ -n "${HOST:-}" ] && [ -n "${OLD:-}" ] || { echo "no host/root for cluster '$CID' in config/clusters.json"; exit 2; }
[ "$OLD" != "$NEW" ] || { echo "that is already the cluster's root"; exit 2; }

# The desk must be stopped: a turn writing into a tree while it is copied would lose what it wrote.
if curl -s -m 2 -o /dev/null "http://127.0.0.1:${DESK_PORT:-8770}/"; then
  echo "The desk is still running on port ${DESK_PORT:-8770}. Stop it first:  ./desk.sh stop"
  exit 1
fi

echo "cluster $CID ($HOST)"
echo "   from $OLD"
echo "     to $NEW"
echo "  trees $TREES"

ssh -o BatchMode=yes "$HOST" "OLD=$(printf %q "$OLD") NEW=$(printf %q "$NEW") TREES=$(printf %q "$TREES") FORCE=${FORCE:-0} bash -s" <<'REMOTE'
set -u
fail() { echo "   FAILED: $*"; echo "   nothing was swapped for this tree: the original is untouched."; exit 1; }

echo
echo "on $(hostname -s): no agent may be writing"
if [ "$FORCE" != 1 ] && pgrep -u "$(id -u)" -f 'claude' >/dev/null 2>&1; then
  echo "   a claude process is still running here. Stop the desk, wait for the turns to end, and run it again."
  echo "   (if that process is your own session, re-run with FORCE=1)"
  exit 1
fi
echo "   none running"

for name in $TREES; do
  src="$OLD/$name"; dst="$NEW/$name"
  echo
  echo "== $name"
  if [ -L "$src" ]; then echo "   already a symlink -> $(readlink "$src"), skipped"; continue; fi
  [ -d "$src" ] || { echo "   $src is not a directory, skipped"; continue; }
  mkdir -p "$NEW" || fail "cannot create $NEW"
  echo "   copying $src -> $dst"
  rsync -a --delete "$src/" "$dst/" || fail "rsync"
  sc=$(find "$src" \( -type f -o -type l \) | wc -l); dc=$(find "$dst" \( -type f -o -type l \) | wc -l)
  sb=$(find "$src" -type f -printf '%s\n' | awk '{s+=$1} END {print s+0}')
  db=$(find "$dst" -type f -printf '%s\n' | awk '{s+=$1} END {print s+0}')
  echo "   files $sc -> $dc, bytes $sb -> $db"
  [ "$sc" = "$dc" ] || fail "file count differs"
  [ "$sb" = "$db" ] || fail "byte total differs"
  d=$(rsync -ani --delete "$src/" "$dst/" | grep -v '^\.' | head -5)
  [ -z "$d" ] || { echo "$d"; fail "a second rsync pass still sees differences"; }
  echo "   verified"
  mv "$src" "$src.hdd.bak" || fail "renaming the original"
  ln -s "$dst" "$src" || fail "the original is at $src.hdd.bak; put it back with: mv $src.hdd.bak $src"
  echo "   $src -> $(readlink "$src")   (original kept as $name.hdd.bak)"
  t="$src/.write-test.$$"
  if echo ok > "$t" 2>/dev/null && [ "$(cat "$t" 2>/dev/null)" = ok ]; then
    echo "   writing through the old path works (pool: $(lfs getstripe -p "$t" 2>/dev/null | tr -d ' \n' || echo '?'))"
    rm -f "$t"
  else
    rm -f "$t" 2>/dev/null
    fail "cannot write through the new symlink"
  fi
done

if [ -e "$HOME/.claude/projects" ] || [ -L "$HOME/.claude/projects" ]; then
  echo
  echo "== ~/.claude/projects (the agents' sessions)"
  echo "   was -> $(readlink "$HOME/.claude/projects" 2>/dev/null || echo '(a real directory, left alone)')"
  if [ -L "$HOME/.claude/projects" ]; then
    ln -sfn "$NEW/claude-projects" "$HOME/.claude/projects" || fail "repointing ~/.claude/projects"
    echo "   now -> $(readlink "$HOME/.claude/projects")"
    echo "   sessions visible: $(ls -1 "$HOME/.claude/projects" 2>/dev/null | wc -l)"
  fi
fi

echo
echo "DONE."
echo "The originals are kept as <name>.hdd.bak under $OLD; delete them once you are happy (that frees the old pool)."
REMOTE
rc=$?

echo
if [ $rc -eq 0 ]; then
  echo "Start the desk again:  ./desk.sh start"
  echo "Then open a work's chat: its folder and session are where they were, now served from $NEW."
else
  echo "Stopped with errors (exit $rc). Nothing was swapped unless a line above says so; the undo steps are at the top of this script."
fi
exit $rc
