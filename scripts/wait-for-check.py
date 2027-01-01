#!/usr/bin/python3
"""Waits for GitHub's check of a commit and says how it ended.

Sometimes GitHub has no machine. Then nothing ran, and the check is started again, at most three
times. Exits with 0 when the check is green, 1 when it is red and 2 when there is no result.

Usage: wait-for-check.py [<commit>]    without one, the last commit of this worktree
"""
import json
import os
import subprocess
import sys
import time

MINUTE = 60


def output(*command):
    """What a command prints. Without an answer there is no result."""
    try:
        return subprocess.run(
            command, check=True, stdout=subprocess.PIPE, text=True, timeout=MINUTE).stdout
    except (OSError, subprocess.SubprocessError) as error:
        print(error, file=sys.stderr)
        sys.exit(2)


def github(path):
    return json.loads(output("gh", "api", "repos/{owner}/{repo}/" + path))


def ending(run):
    """How a finished attempt ended, and what to know about it."""
    if run["conclusion"] == "success":
        return "green", ""
    jobs = github(f"actions/runs/{run['id']}/attempts/{run['run_attempt']}/jobs")["jobs"]
    failed = [s["name"] for job in jobs for s in job["steps"] if s["conclusion"] == "failure"]
    if failed:
        return "red", ", ".join(failed)
    # No step failed. Only GitHub's message tells a missing machine from a newer push.
    notes = [note for job in jobs for note in github(f"check-runs/{job['id']}/annotations")]
    message = " ".join(note["message"] for note in notes)
    if "not acquired by Runner" in message:
        return "no machine", message
    if "higher priority waiting request" in message:
        return "replaced", "a newer push has its own check"
    return run["conclusion"], message


def wait(commit):
    """Starts the check again where there was no machine. Returns the exit code."""
    print(f"Waiting for the check of {commit[:7]}.", flush=True)
    start = time.monotonic()
    old = None  # Right after a new start GitHub can still show the attempt before it.
    while time.monotonic() - start < 90 * MINUTE:
        runs = github(f"actions/workflows/ci.yml/runs?head_sha={commit}")["workflow_runs"]
        run = runs[0] if runs else None
        if run and run["status"] == "completed" and (run["id"], run["run_attempt"]) != old:
            how, details = ending(run)
            print(f"{how}: {details or run['html_url']}", flush=True)
            if how == "red":
                print(f"The log: gh run view {run['id']} --log-failed")
                return 1
            if how != "no machine":
                return 0 if how == "green" else 2
            if run["run_attempt"] > 3:
                print("It was started again three times already. Try later.")
                return 2
            output("gh", "run", "rerun", str(run["id"]))
            old = run["id"], run["run_attempt"]
            print(f"Started again, attempt {run['run_attempt'] + 1}.", flush=True)
        elif not run and time.monotonic() - start > 3 * MINUTE:
            print("There is none. Is it pushed? A merge conflict also keeps the check from starting.")
            return 2
        time.sleep(20)
    print("Still no result after 90 minutes.")
    return 2


if __name__ == "__main__":
    os.chdir(os.path.dirname(os.path.abspath(__file__)))
    name = sys.argv[1] if len(sys.argv) > 1 else "HEAD"
    commit = output("git", "rev-parse", "--verify", name + "^{commit}").strip()
    try:
        sys.exit(wait(commit))
    except Exception as error:  # An answer that cannot be read does not make the check red.
        print(f"GitHub's answer cannot be read: {error!r}", file=sys.stderr)
        sys.exit(2)
