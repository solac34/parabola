# Agent prompts

The three roles a level 6 or 7 run is made of. These files hold the prompt only. They carry no model and no effort, because those come from `config/levels.yaml`.

A run happens in a worktree of the target repo, so that repo's own `.claude/agents/` is what Claude Code would find there, not ours. The runner gets around that by passing the agents inline: it reads these files, takes model and effort for the level from the config, and builds the JSON for `--agents`. The orchestrator is the main session, started with `--agent orchestrator`, and it is allowed to spawn `worker` and `verifier` only.

| File | Role | Model and effort from |
| --- | --- | --- |
| `orchestrator.md` | main session, plans and integrates | `levels.<n>.orchestrator` |
| `worker.md` | does one part | `levels.<n>.workers` |
| `verifier.md` | independent check, level 7 only | `levels.7.verifier` |

## Still to confirm when the runner is built

Claude Code 2.1.280 or newer is required. `--agent`, `--agents <json>` and `--effort` are in its `--help`. Two things are documented for current versions and not yet tried on this one:

1. That an agent passed through `--agents` JSON has its `effort` applied, not only its `model`.
2. That `tools: Agent(worker, verifier)` on the main agent limits which subagents it can spawn.

If either does not hold on your version, update Claude Code before working around it.
