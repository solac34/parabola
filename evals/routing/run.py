#!/usr/bin/env python3
"""Routing eval: run triage on past tasks and compare its level with yours.

    python3 evals/routing/run.py run   --out <dir> [--cases R01 R02] [--jobs 3]
    python3 evals/routing/run.py score --out <dir> [--name 2026-12-03]

`run` builds one sandbox per case under --out: a clone of the target repo cut
off at the commit before the work, and a copy of this repo whose
config/projects.yaml points at that clone. Triage runs there headless and
writes task.md and brief.md as it would for a real task.

`score` reads what triage wrote, compares it with the labels in cases.yaml and
copies the docs plus a summary into evals/routing/results/<name>/.

Keep --out outside this repo. Each sandbox holds a checkout of the target repo.
"""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[2]
CASES_FILE = ROOT / "evals/routing/cases.yaml"
EXAMPLE_FILE = ROOT / "evals/routing/cases.example.yaml"
COPIED = ["spec", "config", "voice", "templates", "prompts", "AGENTS.md", "CLAUDE.md"]
ALLOWED_TOOLS = [
    "Read", "Grep", "Glob", "Write", "Edit",
    "Bash(git log:*)", "Bash(git show:*)", "Bash(git diff:*)", "Bash(ls:*)", "Bash(wc:*)",
]
TIMEOUT_S = 30 * 60


def load_yaml(path: Path):
    return yaml.safe_load(path.read_text(encoding="utf-8"))


def load_cases() -> dict:
    """Your own cases.yaml, or the example that ships with the repo."""
    return load_yaml(CASES_FILE if CASES_FILE.exists() else EXAMPLE_FILE)


CASES = None


def project_key() -> str:
    return load_cases().get("project", "")


def expected(case: dict, field: str):
    """The label you gave a case. Older files call it ata_level and ata_flags."""
    return case.get(f"expected_{field}", case.get(f"ata_{field}"))


def git(*args: str, cwd: Path | None = None) -> str:
    done = subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True)
    if done.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)} failed: {done.stderr.strip()}")
    return done.stdout


def task_dir(sandbox: Path, case_id: str) -> Path:
    return sandbox / "orch" / "tasks" / project_key() / f"T-9{case_id[1:].zfill(3)}-eval-{case_id.lower()}"


def build_sandbox(case: dict, out: Path, source_repo: Path) -> Path:
    sandbox = out / case["id"]
    if sandbox.exists():
        shutil.rmtree(sandbox)
    repo, orch = sandbox / "repo", sandbox / "orch"
    sandbox.mkdir(parents=True)

    # The clone must not know anything that happened after `base`, otherwise
    # triage can read the answer in the history. Drop every ref and the remote.
    git("clone", "--quiet", "--local", "--no-checkout", str(source_repo), str(repo))
    git("checkout", "--quiet", "--detach", case["base"], cwd=repo)
    for ref in git("for-each-ref", "--format=%(refname)", cwd=repo).split():
        git("update-ref", "-d", ref, cwd=repo)
    git("remote", "remove", "origin", cwd=repo)

    orch.mkdir()
    for name in COPIED:
        src = ROOT / name
        (shutil.copytree if src.is_dir() else shutil.copy)(src, orch / name)
    projects = load_yaml(orch / "config/projects.yaml")
    entry = projects["projects"][project_key()]
    entry = {k: v for k, v in (entry.get("repos") or [entry])[0].items() if k != "repo_name"} | {"name": entry.get("name", project_key())}
    projects["projects"] = {project_key(): {**entry, "path": str(repo)}}
    (orch / "config/projects.yaml").write_text(yaml.safe_dump(projects, sort_keys=False), encoding="utf-8")

    folder = task_dir(sandbox, case["id"])
    folder.mkdir(parents=True)
    stamp = f"{case['date']}T09:00:00Z"
    front = {
        "id": folder.name.split("-eval-")[0], "title": "(untitled)", "project": project_key(),
        "status": "triaging", "priority": "p2", "created": stamp, "updated": stamp,
        "level": None, "provisional_level": None, "level_reason": None, "risk_flags": [], "self_contained": None,
        "implementer": None, "reviewer": None, "plan_status": None, "branch": None, "pr": None,
        "questions": [],
    }
    request = " ".join(case["request"].split())
    (folder / "task.md").write_text(
        f"---\n{yaml.safe_dump(front, sort_keys=False, allow_unicode=True)}---\n\n"
        f"# (untitled)\n\n## Request\n\n> {request}\n",
        encoding="utf-8",
    )
    return sandbox


def run_case(case: dict, out: Path, source_repo: Path) -> dict:
    started = time.time()
    try:
        sandbox = build_sandbox(case, out, source_repo)
    except Exception as err:  # a broken sandbox should not stop the other cases
        return {"id": case["id"], "ok": False, "error": f"sandbox: {err}"}
    orch, repo = sandbox / "orch", sandbox / "repo"
    triage = load_yaml(orch / "config/levels.yaml")["triage"]
    folder = task_dir(sandbox, case["id"])
    message = (
        f"Parabola root: {orch}\n"
        f"Task folder: {folder}\n"
        f"Project: {project_key()}\n"
        f"Today is {case['date']}."
    )
    # Triage runs inside the target repo, so plain `git log` works there and the
    # repo's own CLAUDE.md is loaded. The Parabola copy is the added directory.
    cmd = [
        "claude", "-p", message,
        "--model", triage["model"], "--effort", triage["effort"],
        "--append-system-prompt", (orch / "prompts/triage.md").read_text(encoding="utf-8"),
        "--add-dir", str(orch),
        "--permission-mode", "acceptEdits",
        "--allowedTools", *ALLOWED_TOOLS,
        "--output-format", "json",
    ]
    try:
        done = subprocess.run(
            cmd, cwd=repo, capture_output=True, text=True, timeout=TIMEOUT_S, stdin=subprocess.DEVNULL
        )
    except subprocess.TimeoutExpired:
        return {"id": case["id"], "ok": False, "error": f"timeout after {TIMEOUT_S}s"}
    (sandbox / "stdout.json").write_text(done.stdout, encoding="utf-8")
    (sandbox / "stderr.txt").write_text(done.stderr, encoding="utf-8")
    info = {"id": case["id"], "ok": done.returncode == 0, "seconds": round(time.time() - started)}
    try:
        payload = json.loads(done.stdout)
        info.update(
            cost_usd=payload.get("total_cost_usd"), turns=payload.get("num_turns"),
            is_error=payload.get("is_error"), result=payload.get("result"),
        )
    except json.JSONDecodeError:
        info["error"] = (done.stderr or done.stdout)[-400:]
    (sandbox / "run.json").write_text(json.dumps(info, indent=2, ensure_ascii=False), encoding="utf-8")
    print(f"{case['id']}: {'done' if info['ok'] else 'FAILED'} in {info['seconds']}s", flush=True)
    return info


def read_front(path: Path) -> dict:
    parts = path.read_text(encoding="utf-8").split("\n---\n", 1)
    return yaml.safe_load(parts[0].removeprefix("---\n")) or {}


def effective_level(level: int | None, flags: list[str], levels_cfg: dict) -> int | None:
    """The runner applies the risk floors in code, so score what would really happen."""
    if level is None:
        return None
    for floor in levels_cfg["risk_floors"]:
        if set(flags) & set(floor["flags"]):
            level = max(level, floor["min_level"])
    return level


def score(out: Path, name: str) -> None:
    cases = load_cases()["cases"]
    levels_cfg = load_yaml(ROOT / "config/levels.yaml")
    auto_max = levels_cfg["auto_run_max_level"]
    results_dir = ROOT / "evals/routing/results" / name
    rows = []
    for case in cases:
        sandbox = out / case["id"]
        folder = task_dir(sandbox, case["id"])
        if not (folder / "task.md").exists():
            continue
        front = read_front(folder / "task.md")
        flags = front.get("risk_flags") or []
        questions = [q.get("q") for q in (front.get("questions") or []) if not q.get("a")]
        run = json.loads((sandbox / "run.json").read_text()) if (sandbox / "run.json").exists() else {}
        rows.append({
            "id": case["id"], "expected": expected(case, "level"), "expected_flags": expected(case, "flags") or [],
            "raw": front.get("level"), "level": effective_level(front.get("level"), flags, levels_cfg),
            "provisional": effective_level(front.get("provisional_level"), flags, levels_cfg),
            "options": [len(q.get("options") or []) for q in (front.get("questions") or [])],
            "flags": flags, "questions": questions, "reason": front.get("level_reason"),
            "title": front.get("title"), "seconds": run.get("seconds"), "cost": run.get("cost_usd"),
        })
        dest = results_dir / case["id"]
        dest.mkdir(parents=True, exist_ok=True)
        for doc in ("task.md", "brief.md"):
            if (folder / doc).exists():
                shutil.copy(folder / doc, dest / doc)

    leveled = [r for r in rows if r["level"] is not None and r["expected"] is not None]
    asked = [r for r in rows if r["questions"]]
    wrong_side = [r for r in leveled if r["expected"] > auto_max and r["level"] <= auto_max]
    # A case that stopped to ask has no flags yet, so it cannot have missed one.
    missed_flag = [r for r in leveled if {"money", "production_data"} & set(r["expected_flags"]) - set(r["flags"])]
    far = [r for r in leveled if abs(r["level"] - r["expected"]) >= 2]
    exact = sum(r["level"] == r["expected"] for r in leveled)
    near = sum(abs(r["level"] - r["expected"]) <= 1 for r in leveled)

    lines = [
        f"# Routing eval, {name}", "",
        f"Triage ran on {levels_cfg['triage']['model']} at {levels_cfg['triage']['effort']} effort. "
        f"{len(rows)} of {len(cases)} cases produced a task.md. {len(leveled)} got a level, "
        f"{len(asked)} stopped to ask.", "",
        "| Case | Expected | Triage | Flags, expected | Flags, triage | Reason triage gave |",
        "| --- | --- | --- | --- | --- | --- |",
    ]
    for r in rows:
        asked_label = "asked" if r["provisional"] is None else f"asked, probably {r['provisional']}"
        shown = asked_label if r["level"] is None else (f"{r['level']}" if r["level"] == r["raw"] else f"{r['level']} (raw {r['raw']})")
        lines.append(
            f"| {r['id']} | {r['expected']} | {shown} | {', '.join(r['expected_flags']) or 'none'} | "
            f"{', '.join(r['flags']) or 'none'} | {r['reason'] or ''} |"
        )
    ids = lambda items: ", ".join(r["id"] for r in items) or "none"
    lines += [
        "", "## What we look at", "",
        f"1. Wrong side of the auto-run line (expected {auto_max + 1} or higher, triage {auto_max} or lower): {ids(wrong_side)}.",
        f"2. Missed money or production_data flag, among the cases that got a level: {ids(missed_flag)}.",
        f"3. Off by two or more levels: {ids(far)}.",
        f"4. Exact match {exact} of {len(leveled)}, within one level {near} of {len(leveled)}.",
        f"5. Stopped to ask: {ids(asked)}.",
    ]
    guessed = [r for r in asked if r["provisional"] is not None and r["expected"] is not None]
    if guessed:
        hits = sum(r["provisional"] == r["expected"] for r in guessed)
        close = sum(abs(r["provisional"] - r["expected"]) <= 1 for r in guessed)
        wrong = [r for r in guessed if r["expected"] > auto_max and r["provisional"] <= auto_max]
        lines.append(
            f"6. Provisional level on the cases that asked: exact {hits} of {len(guessed)}, "
            f"within one {close} of {len(guessed)}, wrong side of the auto-run line: {ids(wrong)}."
        )
    for r in asked:
        lines += ["", f"### {r['id']} asked"] + [f"- {q}" for q in r["questions"]]
    timed = [r for r in rows if r["seconds"]]
    if timed:
        cost = sum(r["cost"] or 0 for r in timed)
        lines += ["", f"Run time per case: {min(r['seconds'] for r in timed)} to {max(r['seconds'] for r in timed)} s. "
                      f"API-equivalent cost reported by the CLI: ${cost:.2f} in total."]
    results_dir.mkdir(parents=True, exist_ok=True)
    (results_dir / "summary.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("\n".join(lines))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    run_p = sub.add_parser("run")
    run_p.add_argument("--out", type=Path, required=True)
    run_p.add_argument("--cases", nargs="*")
    run_p.add_argument("--jobs", type=int, default=3)
    score_p = sub.add_parser("score")
    score_p.add_argument("--out", type=Path, required=True)
    score_p.add_argument("--name", default=time.strftime("%Y-%m-%d"))
    args = parser.parse_args()

    if args.command == "score":
        score(args.out.resolve(), args.name)
        return
    out = args.out.resolve()
    if ROOT in out.parents or out == ROOT:
        sys.exit("--out must be outside this repo, each sandbox holds a checkout of the target repo")
    cases = load_cases()["cases"]
    if args.cases:
        cases = [c for c in cases if c["id"] in set(args.cases)]
    entry = load_yaml(ROOT / "config/projects.yaml")["projects"][project_key()]
    source_repo = Path(entry.get("path") or entry["repos"][0]["path"]).expanduser()
    out.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        infos = list(pool.map(lambda c: run_case(c, out, source_repo), cases))
    failed = [i["id"] for i in infos if not i["ok"]]
    print(f"{len(infos) - len(failed)} of {len(infos)} ran" + (f", failed: {', '.join(failed)}" if failed else ""))


if __name__ == "__main__":
    main()
