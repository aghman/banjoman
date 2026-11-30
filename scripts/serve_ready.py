#!/usr/bin/env python3
"""One dispatcher tick: give each idle profile its next ready bead.

Idle = no bead currently assigned to that profile in in_progress.
Candidate = ready, non-epic, labeled agent:<profile>, not needs:hardware.
Caps at 2 dispatches per tick. Prints one line per dispatch, nothing when idle.
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
from pathlib import Path

PROFILES = ["backend-dev", "frontend-dev", "qa-engineer", "devops-engineer"]
CAP = 2
ROOT = Path(__file__).resolve().parent.parent
DRY_RUN = "--dry-run" in sys.argv[1:]


def bd_json(*args: str):
    out = subprocess.run(["bd", *args, "--json"], cwd=ROOT, capture_output=True, text=True)
    if out.returncode != 0:
        raise SystemExit(f"bd {' '.join(args)} failed: {out.stderr.strip()}")
    return json.loads(out.stdout or "[]")


def live_pidfile(profile: str) -> int | None:
    pidfile = ROOT / ".build" / "agent-logs" / f"{profile}.pid"
    if not pidfile.exists():
        return None
    try:
        pid = int(pidfile.read_text().strip())
    except ValueError:
        pidfile.unlink(missing_ok=True)
        return None
    try:
        os.kill(pid, 0)
    except OSError:
        pidfile.unlink(missing_ok=True)
        return None
    return pid


def main() -> int:
    busy = {i.get("assignee") for i in bd_json("list", "--status", "in_progress")}
    busy |= {p for p in PROFILES if live_pidfile(p)}
    ready = bd_json("ready", "--exclude-type", "epic")
    served = 0

    for profile in PROFILES:
        if served >= CAP:
            break
        if profile in busy:
            continue

        label = f"agent:{profile}"
        candidates = [
            i for i in ready
            if label in (i.get("labels") or [])
            and "needs:hardware" not in (i.get("labels") or [])
        ]
        candidates.sort(key=lambda i: (i.get("priority", 9), i.get("created_at", "")))
        if not candidates:
            continue

        bead = candidates[0]["id"]
        if DRY_RUN:
            print(f"would serve {bead} to {profile}")
            served += 1
            continue

        run = subprocess.run(
            [str(ROOT / "scripts" / "serve-bead.sh"), profile, bead],
            cwd=ROOT, capture_output=True, text=True,
        )
        text = (run.stdout + run.stderr).strip()
        print(text if run.returncode == 0 else f"skip {bead}/{profile}: {text}")
        served += 1

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
