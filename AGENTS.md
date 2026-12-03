# Parabola

A Mac task manager with an hourly automation behind it. The user opens a task in the app, the automation reads it, writes two docs for it, decides how hard it is, and hands it to the right agent. Small tasks start on their own. Bigger ones wait for the user.

This file is the shared context for every agent that works in this repo. Claude Code reads it through `CLAUDE.md`, Codex reads it directly.

## How a task moves

1. The user creates a task in the app. It lands in `tasks/<project>/<id>-<slug>/task.md` with status `inbox`.
2. Once an hour the runner checks for `inbox` tasks. If there are none it exits without calling a model.
3. Triage reads the target repo and writes `task.md` (for people) and `brief.md` (for agents), then sets a level from 1 to 7. If something is unclear it writes its questions into the task and stops at `needs_input`. It does not guess.
4. Levels 1 to 3 start on their own. Level 4 and up wait for approval in the app.
5. The run happens in a git worktree of the target repo, on its own branch. The first commit on that branch adds the two docs under the repo's `docs/tasks/`. The work follows. The run ends with a pull request.
6. Whoever did not write the code reviews it. Claude's work goes to Codex, Codex's work goes to Claude.

The full rules are in `spec/status-flow.md`. The file format is in `spec/task-schema.md`.

## Layout

```
config/projects.example.yaml  how to seed projects by hand, setup does it in the app
state/                 everything personal, never committed: parabola.sqlite
                       (projects, sections, repos, settings, the chosen voice),
                       voice/ (the voice in use) and voice-library/ (your own cases)
config/levels.yaml     the 7 levels, which model and effort each one gets
spec/                  file format and status rules, the contract between app and runner
templates/             skeletons for task.md and brief.md
voice/style-guide.md   how docs for people should sound, the base every voice builds on
voice/presets/         Data team and Backend team voices, each with made-up example
                       cases, so the repo carries no company data
voice/corrections/     the user's edits to generated docs, raw material for new rules
prompts/triage.md      how a task gets its docs and its level
prompts/product-pass.md  the product questions Codex asks of a draft
prompts/agents/        orchestrator, worker and verifier for level 6 and 7 runs
evals/routing/         checks triage's levels against yours, on cases you keep locally
tasks/                 working state for every task, one folder each, not committed
prompts/implement.md   what an agent doing a level 1 to 5 task is told
prompts/review.md      what the reviewing agent is told
Sources/ParabolaCore/  Swift library the app and the CLI share: task files,
                       status rules, config, routing, voice lint, and the
                       triage, run, review and tick steps
Sources/parabola/      the CLI: list, new, lint, triage, questions, answer,
                       approve, run, review, revise, publish, tick, projects,
                       voice, automation
Tests/                 tests that read the real config and the voice examples,
                       and run the whole loop against fake agents in a temp repo
Sources/ParabolaApp/   the SwiftUI Mac app: setup assistant, task list, question
                       cards, approve and send back, quick add on ⌥ Space,
                       menu bar count
scripts/build-app.sh   builds build/Parabola.app
ops/README.md          how the hourly tick is turned on and what it does
```

The app reads and writes the same task files as the CLI and calls the same core functions. It starts agent work in two cases only. Triage now runs the same triage the hourly tick runs. Run now starts `parabola tick --task <id>` as a process of its own, which runs that one ready task and its review the way the tick would, under the tick's lock. A run never lives inside the app, so closing the app changes nothing about the automation.

To check the app's layout without clicking through it, `swift run ParabolaApp --snapshot <dir>` renders the main screens in light and dark to PNG files, with sample tasks in a temporary copy of the repo.

## Projects with several repos

A project can hold more than one repo, for example a dashboard and the services behind it. Triage reads all of them and names the ones the work touches. A run gets a worktree in every repo of the project, so the agent can change one the brief did not name, and the runner opens a pull request only in the repos that got commits. Each of those pull requests links the others.

## Who may do what

An implementing agent can read, edit and commit inside its worktree, and run the commands its project lists under `allowed_commands`. It cannot push, fetch, switch branches or call `gh`. Pushing the branch, opening the pull request and posting the review are done by the runner's own code in `Workspace.swift` and `Run.swift`, after it has checked what the agent left behind. Keep it that way.

## Build and test

```bash
swift build
swift test
swift run parabola list
```

The status rules in `Sources/ParabolaCore/StatusFlow.swift` mirror the table in `spec/status-flow.md`. Change both together. The voice lint in `VoiceLint.swift` mirrors the last section of `voice/style-guide.md`, and a test fails if any example under `voice/presets/` stops passing it.

## Rules

1. Everything written to disk is in English. Code, comments, commit messages, docs, briefs. The one exception is the Request section of a `task.md`, which keeps the user's words as he typed them.
2. Never merge a pull request. Never push to a target repo's default branch. Work goes on a task branch and stops at a PR.
3. Task state lives in the frontmatter of `tasks/.../task.md` in this repo and nowhere else. The copy inside a target repo is a published record, not state.
4. Models and effort come from `config/levels.yaml`. Do not hard-code a model name in code or in a prompt.
5. A task that touches production data or money is level 5 at minimum and never starts on its own.
6. If you are not sure about something, write the question down and stop. A wrong assumption costs more than a one hour wait.
7. Docs written for people should read like a colleague explaining the work across the table. Short sentences, cause before conclusion, no filler, no headings for the sake of headings. Read the style guide and at least one example case of the voice in use before writing one.

## Voice

Prompts never point at a fixed folder for the voice. The runner passes a voice folder, `state/voice/`, built from the choice made in setup: the base guide in `voice/style-guide.md` with its "Who is talking" section replaced by the chosen profile and the user's own description, and that choice's example cases next to it. `parabola voice` lists the choices and switches between them.

## Tooling

Parabola drives three command line tools: Claude Code, the Codex CLI and GitHub's `gh`. Setup finds them, checks they are signed in and saves their paths in the local database, which `config/levels.yaml` is laid over. Claude Code must be 2.1.280 or newer to call the models in `config/levels.yaml`. Without Codex, Claude reviews its own work in a separate session. Without `gh`, runs stay on the Mac.

Building the app needs Xcode. `scripts/build-app.sh` builds `build/Parabola.app` with the CLI inside it.
