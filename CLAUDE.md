@AGENTS.md

## Claude Code notes

The project context is in `AGENTS.md` above so that Claude and Codex read the same thing. Change it there, not here.

For level 6 and 7 tasks the orchestrator and its subagents are prompts under `prompts/agents/`. The runner passes them to Claude Code inline and takes model and effort from `config/levels.yaml`, see `prompts/agents/README.md`. Do not put copies in `.claude/agents/`.
