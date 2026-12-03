# Task schema

A task is a folder. The app and the runner both read and write it, so this file is the contract between them. If the two ever disagree, this file wins and the code gets fixed.

## Where a task lives

```
tasks/<project>/<id>-<slug>/
  task.md      for people, carries the state in its frontmatter
  brief.md     for the agent that does the work
  runs/        one log per run, not committed
```

`<project>` is a key from `config/projects.yaml`. `<id>` looks like `T-0042`, four digits, counted across all projects. The next id is the highest existing one plus one. `<slug>` is a few lowercase words joined with hyphens, set once at creation and never renamed.

## Two copies, one source of state

The folder above is the working copy. It exists from the moment the user creates the task.

When a run starts, the runner copies `task.md` and `brief.md` into the target repo's worktree at `<docs_path>/<id>-<slug>/` and commits them first. That copy is what teammates read on GitHub. It travels with the pull request and lands on the default branch when the PR merges.

Who owns the text changes over time:

1. Before the run, the working copy is the source. Triage and the user edit it here.
2. During the run, the published copy is the source. The agent may update the doc body there, for example to fill in the Outcome section.
3. After the run, the runner copies the doc bodies back into the working copy.

State never leaves this repo. The published `task.md` keeps only `id`, `title`, `project`, `level` and `created` in its frontmatter.

## Frontmatter of task.md

```yaml
---
id: T-0042
title: Cap the date range on Creative Overview at the pLTV-ready day
project: example-data
status: inbox
priority: p1
created: 2026-12-03T12:20:00Z
updated: 2026-12-03T12:20:00Z

level: null
provisional_level: null
level_reason: null
risk_flags: []
self_contained: null
implementer: null
reviewer: null

plan_status: null
branch: null
pr: null
questions: []
---
```

| Field | Set by | Meaning |
| --- | --- | --- |
| `id`, `project`, `created` | app | Fixed at creation. |
| `title` | app, triage | the user's wording at first. Triage may tighten it. |
| `status` | app, runner | One of the values in `status-flow.md`. |
| `priority` | app | `p0` to `p3`. `p0` is drop everything. Only the user sets it. |
| `updated` | app, runner | Changes on every write. |
| `level` | triage | 1 to 7, see `config/levels.yaml`. The user can override it in the app. |
| `level_reason` | triage | One sentence a person can argue with. |
| `risk_flags` | triage | Any of `production_data`, `money`, `irreversible`, `external_api`, `multi_repo`. |
| `self_contained` | triage | True when `brief.md` alone is enough to do the work. Codex only takes tasks where this is true. |
| `implementer`, `reviewer` | triage, runner | `claude` or `codex`. Never the same value. Triage writes `claude` and `codex`. The runner swaps them when it hands a task to Codex, see `codex_roles` in `config/levels.yaml`. |
| `plan_status` | runner, app | `null`, `pending` or `approved`. Used only where the level has `plan_needs_approval`. The first run writes `plan.md` and sets `pending`. the user's approval sets `approved` and the second run does the work. |
| `repos` | triage, runner | Names of the project's repos the work touches, the main one first. Triage writes what it expects, the runner overwrites it with the repos that actually got commits. |
| `branch`, `pr` | runner | Filled when the run starts and when the PR opens. The branch has the same name in every repo. `pr` is the first pull request. |
| `prs` | runner | Every pull request of the task, one per repo that got work. The task is done when all of them are merged. |
| `provisional_level` | triage | Set only while questions are open: the level the task would get if the user picked the first option of every question. The app shows it as "probably level 4". |
| `questions` | triage, app | A list of questions, see below. Triage writes the question and its options, the user's answer goes into `a`. |

## Questions

Triage does not guess. When the repo cannot answer something that changes what gets built, it asks, and it asks in a way that takes one tap to answer.

```yaml
questions:
  - q: The weekly revenue query also feeds the Finance tab, where the number is labelled Gross. Should that tab move to Net too?
    options:
      - label: Only the report
        detail: The tab keeps Gross, as its column says. Smallest change, nothing on the dashboard moves.
      - label: Both
        detail: The tab's column is renamed to Net and its numbers drop by tax and fees.
    a: null
```

The first option is the one triage would go with. The app shows each question as a card: the question, the options as buttons with the first one marked as suggested, and a free-text "Other" that the app adds itself. `a` holds the label of the option the user picked, or his own words.

When every question has an answer the app moves the task back to `inbox`, and the next triage run reads the answers.

Timestamps are UTC in ISO 8601. The app shows them in local time.

## Body of task.md

What the user types when creating a task goes under a `## Request` heading and stays there untouched. Triage writes the rest above it. The sections and their tone come from `templates/task.md` and `voice/style-guide.md`. In short: why this matters, what will change, how it will be done, how we will know it is done, and after the run, what actually happened.

## brief.md

Written for an agent that has never seen the conversation. No frontmatter. It names the files to read first, what is in scope and what is not, the constraints, the acceptance criteria, the commands that verify the work, and what the final report should contain. The skeleton comes from `templates/brief.md`.

## Projects

A project is one or more repos that change together, and it can sit in a sidebar section. Projects, sections and repos live in `state/parabola.sqlite` under the Parabola root, a local file that is not committed because it lists folders on this machine. The app edits it. The CLI and the hourly tick read it. When the file does not exist yet, everything reads `config/projects.yaml`, and the app seeds the database from it on its first start.

Every run makes a worktree in each repo of the project, so the agent can change any of them. Only the repos it commits to get a pull request.

## Project docs

Each project also has one doc for people and one for agents. Both live in the target repo and their paths are in the project's repo settings. The agent side is `CLAUDE.md` plus `AGENTS.md`. Where a repo has only `CLAUDE.md`, the automation creates `AGENTS.md` from it so that Codex starts with the same context.
