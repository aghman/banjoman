#!/usr/bin/env python3
"""One autonomous pipeline tick for the Banjoman beads crew.

Order matters: commit first, dispatch second. While any profile session is live
this exits silently (a dirty tree mid-edit is not a wave). When the crew is idle:

  1. reclaim stale leases,
  2. if the tree is dirty: verify `make build` + `make test`; if green, commit
     everything, push to origin, and push the beads graph (bd dolt push),
  3. dispatch the next ready bead for each idle profile (respecting the
     needs:hardware label and the per-profile pidfile lock).

If verification fails nothing is committed and nothing new is dispatched — the
tick prints the failure so it reaches the operator instead of silently looping.

  scripts/tick.py [--dry-run]
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
STATE = ROOT / ".build" / "tick-state.json"
LOG = ROOT / ".build" / "tick.log"
PROFILES = ["backend-dev", "frontend-dev", "qa-engineer", "devops-engineer"]
CAP = 4
BUILD_TIMEOUT = 25 * 60
DRY = "--dry-run" in sys.argv[1:]


def log(msg: str) -> None:
    line = f"[{time.strftime('%Y-%m-%d %H:%M:%S')}] {msg}"
    LOG.parent.mkdir(parents=True, exist_ok=True)
    with LOG.open("a", encoding="utf-8") as fh:
        fh.write(line + "\n")
    print(line, flush=True)


def run(cmd: list[str], timeout: int = 300) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, timeout=timeout)


def bd_json(*args: str):
    out = run(["bd", *args, "--json"])
    if out.returncode != 0:
        raise RuntimeError(out.stderr.strip() or f"bd {' '.join(args)} failed")
    return json.loads(out.stdout or "[]")


def pidfile(profile: str) -> Path:
    return ROOT / ".build" / "agent-logs" / f"{profile}.pid"


def live(profile: str) -> bool:
    path = pidfile(profile)
    if not path.exists():
        return False
    try:
        pid = int(path.read_text().strip())
        os.kill(pid, 0)
        return True
    except (ValueError, OSError):
        path.unlink(missing_ok=True)
        return False


def load_state() -> dict:
    if STATE.exists():
        try:
            return json.loads(STATE.read_text())
        except json.JSONDecodeError:
            pass
    return {"committed": []}


def save_state(state: dict) -> None:
    STATE.parent.mkdir(parents=True, exist_ok=True)
    STATE.write_text(json.dumps(state, indent=1))


def verify_green() -> bool:
    log("verifying build")
    build = run(["make", "build", "DERIVED=.build/derivedData-tick"], timeout=BUILD_TIMEOUT)
    (ROOT / ".build" / "tick-build.log").write_text(build.stdout + build.stderr)
    if "BUILD SUCCEEDED" not in build.stdout or build.returncode != 0:
        log("build FAILED — not committing, not dispatching")
        return False
    log("verifying tests")
    test = run(["make", "test", "DERIVED=.build/derivedData-tick"], timeout=BUILD_TIMEOUT)
    (ROOT / ".build" / "tick-test.log").write_text(test.stdout + test.stderr)
    if "TEST SUCCEEDED" not in test.stdout or test.returncode != 0:
        log("tests FAILED — not committing, not dispatching")
        return False
    return True


def commit_wave(state: dict) -> dict:
    status = run(["git", "status", "--porcelain"]).stdout.strip()
    if not status:
        return state
    if DRY:
        print(f"would verify and commit {len(status.splitlines())} changed path(s)")
        return state
    if not verify_green():
        raise SystemExit(2)

    closed = bd_json("list", "--status", "closed")
    already = set(state.get("committed", []))
    new = [b for b in closed if b["id"] not in already]
    new.sort(key=lambda b: b["id"])

    title = f"Banjoman wave: {len(new)} bead(s) closed" if new else "Banjoman: checkpoint"
    body_lines = ["Closed beads in this wave:"]
    body_lines += [f"- {b['id']} {b['title']}" for b in new] or ["- (none; snapshot of working tree)"]
    body_lines += ["", "Verified before commit: make build + make test green."]
    body = "\n".join(body_lines)

    run(["git", "add", "-A"])
    commit = run(["git", "commit", "-m", title, "-m", body])
    if commit.returncode != 0:
        log(f"git commit failed: {(commit.stderr or commit.stdout).strip()}")
        raise SystemExit(4)
    sha = run(["git", "rev-parse", "HEAD"]).stdout.strip()[:7]
    log(f"committed {sha}: {title}")

    push = run(["git", "push", "origin", "main"], timeout=600)
    if push.returncode != 0:
        log(f"git push failed: {push.stderr.strip()}")
        raise SystemExit(4)
    log("pushed to origin/main")

    dolt = run(["bd", "dolt", "push"], timeout=600)
    log(f"bd dolt push rc={dolt.returncode}")

    state["committed"] = sorted(already | {b["id"] for b in closed})
    save_state(state)
    return state


def dispatch(served_already: set[str]) -> list[str]:
    busy = {i.get("assignee") for i in bd_json("list", "--status", "in_progress")}
    busy |= {p for p in PROFILES if live(p)}
    ready = bd_json("ready", "--exclude-type", "epic")
    served: list[str] = []

    for profile in PROFILES:
        if len(served) >= CAP:
            break
        if profile in busy:
            continue
        label = f"agent:{profile}"
        candidates = [
            i for i in ready
            if label in (i.get("labels") or [])
            and "needs:hardware" not in (i.get("labels") or [])
            and i["id"] not in served_already
        ]
        candidates.sort(key=lambda i: (i.get("priority", 9), i.get("created_at", "")))
        if not candidates:
            continue
        bead = candidates[0]["id"]
        if DRY:
            print(f"would serve {bead} to {profile}")
            served.append(bead)
            continue
        out = run([str(ROOT / "scripts" / "serve-bead.sh"), profile, bead])
        text = (out.stdout + out.stderr).strip()
        if out.returncode == 0:
            log(text)
            served.append(bead)
        else:
            log(f"serve refused for {bead}/{profile}: {text}")
    return served


def main() -> int:
    log("tick start")
    busy = [p for p in PROFILES if live(p)]
    state = load_state()

    if busy:
        # Never commit under an in-flight session; keep serving idle profiles.
        log(f"crews busy ({', '.join(busy)}) — skipping commit")
    else:
        run(["bd", "reclaim", "--older-than", "2m"])
        try:
            state = commit_wave(state)
        except SystemExit as exc:
            return int(exc.code or 1)

    dispatched = dispatch(set())
    if not dispatched:
        log("no dispatchable beads for idle profiles")
    else:
        log(f"dispatched: {', '.join(dispatched)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
