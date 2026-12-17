#!/usr/bin/env python3
"""Refuse a commit that adds cluster partition, QoS or account names, cluster usernames or cluster paths
to tracked files.

    python3 tools/check_private.py            check the staged changes (what the pre-commit hook runs)
    python3 tools/check_private.py --all      check every tracked file as it is now
    python3 tools/check_private.py --list     print the names being guarded
    python3 tools/check_private.py --install  install the pre-commit hook in .git/hooks (local, never pushed)

The names come from config/clusters.json and config/site.json (both git-ignored) and from `ssh -G <host>`
(the login user per cluster), so this file holds none of them. Paths are guarded whole and through the
usernames and allocation codes in them. Plain words
that are also ordinary English or Slurm vocabulary (cpu, general, preempt, ...) are not guarded, nor are the
partition names of a cluster marked "public_partitions": true in config/clusters.json.
Bypass once, on purpose: git commit --no-verify.
"""
import json, os, re, stat, subprocess, sys

APP = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CFG = os.path.join(APP, "config", "clusters.json")
SITE = os.path.join(APP, "config", "site.json")
PATH_RX = re.compile(r"(?<![\w/])(?:~|/)[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+){1,}")
COMMON = {"cpu", "gpu", "general", "full", "test", "debug", "normal", "preempt", "interactive", "shared",
          "gpus", "default", "none", "null"}


def names():
    try:
        clusters = json.load(open(CFG))["clusters"]
    except (OSError, ValueError, KeyError):
        return set()
    out = set()
    for c in clusters.values():
        pub = c.get("public_partitions")  # the user allows this cluster's partition names on GitHub
        for p, v in (c.get("partitions") or {}).items():
            if not pub:
                out.add(re.sub(r"\s*\(.*\)$", "", p))
            if isinstance(v, dict) and v.get("qos"):
                out.add(v["qos"])
        for k in ({} if pub else c.get("limits") or {}):
            if not k.endswith("_note") and not k.startswith("user_cap") and "_qos" not in k:
                out.add(k)
            elif k.endswith("_qos"):
                out.add(k)
        out.update(v for v in (c.get("accounts") or {}).values() if isinstance(v, str))
        gw = (c.get("gateway") or {}).get("sbatch", "")
        out.update(re.findall(r"--(?:partition|qos|account)=(\S+)", gw))
    # cluster usernames (ssh config), allocation codes (the first part of "<code>-<cluster>-<kind>" accounts)
    for c in clusters.values():
        if c.get("host"):
            g = subprocess.run(["ssh", "-G", c["host"]], capture_output=True, text=True).stdout
            out.update(re.findall(r"^user (\S+)$", g, re.M))
    text = open(CFG).read() + (open(SITE).read() if os.path.exists(SITE) else "")
    out.update(re.findall(r"\b([a-z0-9]{3,})-(?:delta|dtai)-[a-z]+\b", text))
    # real paths in the configs (placeholders and ~/ paths aside), three or more levels deep
    for m in PATH_RX.findall(text):
        if m.startswith("/") and m.count("/") >= 3 and "<" not in m and "/path/to" not in m:
            out.add(m.rstrip("/."))
    return {n for n in out if n and len(n) >= 3 and n.lower() not in COMMON and not n.startswith("<")}


def pattern(ns):
    return re.compile(r"(?<![\w-])(" + "|".join(re.escape(n) for n in sorted(ns, key=len, reverse=True)) + r")(?![\w])")


def staged_lines():
    diff = subprocess.run(["git", "diff", "--cached", "-U0", "--no-color", "--diff-filter=ACMR"], cwd=APP,
                          capture_output=True, text=True).stdout
    f = None
    for line in diff.splitlines():
        if line.startswith("+++ "):
            f = line[6:] if line.startswith("+++ b/") else None
        elif line.startswith("+") and not line.startswith("+++") and f:
            yield f, line[1:]


def tracked_lines():
    for f in subprocess.run(["git", "ls-files"], cwd=APP, capture_output=True, text=True).stdout.splitlines():
        try:
            for line in open(os.path.join(APP, f), encoding="utf-8"):
                yield f, line.rstrip("\n")
        except (OSError, UnicodeDecodeError):
            continue


def install():
    hook = os.path.join(APP, ".git", "hooks", "pre-commit")
    if os.path.exists(hook) and "check_private.py" not in open(hook).read():
        sys.exit(f"{hook} already exists and is not ours: add `python3 tools/check_private.py || exit 1` to it by hand")
    with open(hook, "w") as fh:
        fh.write('#!/bin/sh\n# Research Desk: keep cluster partition/QoS/account names out of commits.\n'
                 'exec python3 "$(git rev-parse --show-toplevel)/tools/check_private.py"\n')
    os.chmod(hook, os.stat(hook).st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    print("installed", hook)


def main():
    arg = sys.argv[1] if len(sys.argv) > 1 else ""
    if arg == "--install":
        return install()
    ns = names()
    if arg == "--list":
        print("\n".join(sorted(ns)) or "(no config/clusters.json: nothing to guard)")
        return
    if not ns:
        return
    rx = pattern(ns)
    hits = [(f, l, rx.findall(l)) for f, l in (tracked_lines() if arg == "--all" else staged_lines())
            if f not in ("config/clusters.json", "config/site.json") and rx.search(l)]
    if hits:
        print("Cluster names or paths in tracked files (keep them in config/clusters.json / site.json only):", file=sys.stderr)
        for f, l, found in hits[:40]:
            print(f"  {f}: {', '.join(sorted(set(found)))}: {l.strip()[:120]}", file=sys.stderr)
        print("Write them generically instead. Bypass on purpose: git commit --no-verify", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
