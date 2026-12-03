# Status flow

Every task has exactly one status. Only the moves listed here are allowed. The shared Swift package enforces them, so neither the app nor the runner can put a task into a state the other does not expect.

## Statuses

| Status | What it means | Who is expected to act |
| --- | --- | --- |
| `inbox` | Created, nobody has looked at it yet. | runner |
| `triaging` | Triage is reading the repo and writing the docs. | runner |
| `needs_input` | Triage has questions it will not guess the answer to. | The user |
| `triaged` | Docs written, level set, waiting for approval. | The user |
| `ready` | Cleared to run. | runner |
| `running` | An agent is working in a worktree. | runner |
| `in_review` | PR is open, the other vendor is reviewing or has reviewed. | The user |
| `done` | PR merged, or the task needed no code. | nobody |
| `failed` | The run stopped without a usable result. The reason is in the run log. | The user |
| `cancelled` | The user dropped it. | nobody |

## Moves

| From | To | Triggered by | Condition |
| --- | --- | --- | --- |
| `inbox` | `triaging` | runner | Hourly check picked it up. |
| `triaging` | `needs_input` | runner | At least one question has no answer. |
| `triaging` | `triaged` | runner | Level is above the auto-run limit, or a risk flag sets a floor. |
| `triaging` | `ready` | runner | Level is within the auto-run limit and no risk flag blocks it. |
| `triaging` | `failed` | runner | Triage crashed, timed out, or finished without a level and without a question. |
| `needs_input` | `inbox` | app | The user answered every question. The next hourly check triages it again with the answers. |
| `triaged` | `ready` | app | The user approved. They may change the level or the implementer first. |
| `triaged` | `inbox` | app | The user edited the request and wants a fresh triage. |
| `ready` | `running` | runner | A run slot is free. Higher priority goes first, then older first. A task the user did not approve by hand also needs room in the daily auto-run budget, otherwise it waits for the next day. Run now in the app skips the queue and the budget for one task, and waits while a tick holds the lock. |
| `running` | `triaged` | runner | Level 7 only. The orchestrator wrote `plan.md` and stopped. `plan_status` is `pending`. The user reads the plan, and approving it sets `plan_status` to `approved` and moves the task to `ready` again. |
| `running` | `needs_input` | runner | The agent hit a question the repo cannot answer and stopped instead of guessing. The question is added to the task. |
| `running` | `in_review` | runner | PR opened. |
| `running` | `failed` | runner | The agent gave up, verification did not pass, or the process died. |
| `in_review` | `done` | runner | The PR is merged. Checked on the hourly run. |
| `in_review` | `ready` | app | The user wants another pass. Review comments go into the brief. |
| `failed` | `ready` | app | The user wants a retry, usually after raising the level. |
| any open status | `cancelled` | app | The user dropped the task. |

## Limits

The numbers are in `config/levels.yaml`. Three of them shape this flow:

1. `auto_run_max_level` decides which tasks skip approval.
2. `risk_floors` raise the level when a task carries a risk flag. Production data or money means level 5 at least. Something irreversible or a third-party API with side effects means level 4 at least. Either way the task does not auto-run.
3. `limits` caps how many runs happen at once and how many start on their own per day, so a busy inbox cannot burn the whole plan allowance overnight.

## When the Mac is asleep

The runner is a local job. If the Mac is off at the top of the hour, that check is skipped and the next one picks everything up. Nothing is lost, it just waits. A task stuck in `triaging` or `running` because the machine went to sleep mid-run is moved to `failed` on the next check, with that reason in the log. A check that finds the lock held by a Run now still at work leaves everything alone until the next hour.
