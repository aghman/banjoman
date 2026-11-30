#!/usr/bin/env python3
"""Wait for all in-flight Banjoman beads to finish, verify green, then commit+push.

Why this exists: four agent sessions were writing the same checkout when the
commit was requested. Committing a half-written tree (or pushing a red test
target) is worse than committing late, so this supervisor waits for quiescence,
gates on `make build` + `make test`, and only then commits and pushes.

Exit codes: 0 committed+pushed, 2 tree not green (nothing committed),
3 timed out waiting for agents, 4 commit/push failed.
"""
from __future__ import annotations

import json
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOG = ROOT / ".build" / "commit-supervisor.log"
WAIT_SECONDS = 2 * 60 * 60
BUILD_TEST_TIMEOUT = 30 * 60

COMMIT_TITLE = "Banjoman wave 1: data layer, metronome, reference tones, import, build harness"
COMMIT_BODY = """\
First implementation wave driven through beads (35-issue graph).

Data foundation
- GRDB schema v1 + migrations, Codable records, foreign keys, idempotent migrate
- Seed loader: 4 modules / 22 lessons / 67 quiz questions, one transaction
- Repositories (lesson/song/progress) + ObservableQuery live observation

Audio
- Metronome engine: sample-scheduled clicks, 20-300 BPM, 2/4-6/8, drift-free
- Metronome UI with tap tempo
- Per-string reference tones with mic mute + 2s tail

Library
- Import service: drag/drop + file picker, sandbox copy, format detection, dedupe

Build harness
- BanjomanTests XCTest target wired through the Xcode toolchain (`make test`)
- Per-agent derived-data isolation (`make DERIVED=...`)
- Beads dispatcher: scripts/serve-bead.sh, serve_ready.py, bead-prompt.md

Closes beads: ban-elq.1, ban-elq.2, ban-elq.3, ban-959.1, ban-if3.2 (+ in-flight work
from ban-9af.1, ban-959.2, ban-5p3 as of this snapshot).

Note: Resources/GeneralUser GS.sf2 is a 31 MB binary asset (GeneralUser GS 2.0.3,
licence + SHA-256 in Resources/GeneralUser-GS-ATTRIBUTION.md).
"""


def log(msg: str) -> None:
    line = f"[{time.strftime('%H:%M:%S')}] {msg}"
    with LOG.open("a", encoding="utf-8") as fh:
        fh.write(line + "\n")
    print(line, flush=True)


def run(cmd: list[str], timeout: int = 300) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, timeout=timeout)


def bd_json(*args: str):
    out = run(["bd", *args, "--json"])
    if out.returncode != 0:
        raise RuntimeError(out.stderr.strip() or "bd failed")
    return json.loads(out.stdout or "[]")


def in_progress() -> list[dict]:
    return bd_json("list", "--status", "in_progress")


def agent_still_running(bead_id: str) -> bool:
    log_path = ROOT / ".build" / "agent-logs" / f"{bead_id}.log"
    if not log_path.exists():
        return False
    return "EXIT=" not in log_path.read_text(encoding="utf-8", errors="replace")


def wait_for_quiescence() -> int:
    deadline = time.time() + WAIT_SECONDS
    idle_rounds = 0
    while time.time() < deadline:
        beads = in_progress()
        if not beads:
            log("quiescent: no in_progress beads")
            return 0
        running = [b["id"] for b in beads if agent_still_running(b["id"])]
        if running:
            idle_rounds = 0
            log(f"waiting on {len(running)} running agent(s): {', '.join(running)}")
            time.sleep(30)
            continue
        # Every in_progress bead's session has exited; clear stale leases.
        idle_rounds += 1
        run(["bd", "reclaim", "--older-than", "1s"])
        if idle_rounds >= 3:
            log(f"no live agents for {idle_rounds} rounds; proceeding with {[b['id'] for b in in_progress()]} still in_progress")
            return 0
        time.sleep(20)
    log("timed out waiting for agents to finish")
    return 3


def verify_green() -> bool:
    log("running make build")
    build = run(["make", "build", "DERIVED=.build/derivedData-commit"], timeout=BUILD_TEST_TIMEOUT)
    with (ROOT / ".build" / "commit-build.log").open("w", encoding="utf-8") as fh:
        fh.write(build.stdout + build.stderr)
    if "BUILD SUCCEEDED" not in build.stdout or build.returncode != 0:
        log("build is not green; not committing")
        return False

    log("running make test")
    test = run(["make", "test", "DERIVED=.build/derivedData-commit"], timeout=BUILD_TEST_TIMEOUT)
    with (ROOT / ".build" / "commit-test.log").open("w", encoding="utf-8") as fh:
        fh.write(test.stdout + test.stderr)
    if "TEST SUCCEEDED" not in test.stdout or test.returncode != 0:
        log("tests are not green; not committing")
        return False
    log("build and tests are green")
    return True


def commit_and_push() -> int:
    gitignore = ROOT / ".gitignore"
    text = gitignore.read_text(encoding="utf-8")
    if ".DS_Store" not in text:
        gitignore.write_text(text.rstrip("\n") + "\n.DS_Store\n", encoding="utf-8")

    add = run(["git", "add", "-A"])
    if add.returncode != 0:
        log(f"git add failed: {add.stderr.strip()}")
        return 4

    commit = run(["git", "commit", "-m", COMMIT_TITLE, "-m", COMMIT_BODY])
    if commit.returncode != 0:
        log(f"git commit failed: {commit.stderr.strip() or commit.stdout.strip()}")
        return 4
    log(commit.stdout.strip().splitlines()[0])

    push = run(["git", "push", "origin", "main"], timeout=600)
    if push.returncode != 0:
        log(f"git push failed: {push.stderr.strip()}")
        return 4
    log(f"pushed: {push.stderr.strip() or push.stdout.strip()}")

    dolt = run(["bd", "dolt", "push"], timeout=600)
    log(f"bd dolt push: rc={dolt.returncode} {(dolt.stdout + dolt.stderr).strip()[:400]}")
    return 0


def main() -> int:
    LOG.parent.mkdir(parents=True, exist_ok=True)
    log("supervisor started")
    rc = wait_for_quiescence()
    if rc:
        return rc
    if not verify_green():
        return 2
    return commit_and_push()


if __name__ == "__main__":
    raise SystemExit(main())
