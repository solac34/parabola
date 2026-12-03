# The hourly job

Parabola's automation is one command, `parabola tick`, run by launchd at the top of every hour. It is off until you turn it on, because from that moment tasks up to the auto-run level start on their own, push branches and open pull requests.

Turn it on in the app's setup, on the last step, or from the command line:

```bash
parabola automation on
parabola automation status
parabola automation off
```

The plist is written to `~/Library/LaunchAgents/com.parabola.tick.plist` with this Mac's paths, so nothing personal lives in the repo. The log is `~/Library/Logs/Parabola/tick.log`.

## What a tick does

1. Marks a task that was cut off mid-triage or mid-run as failed.
2. Closes tasks whose pull requests were all merged.
3. Triages everything in the inbox.
4. Runs what is ready, one task at a time, and has the other vendor review each run.

If steps 3 and 4 find nothing, no model is called.

## Try it first

```bash
parabola tick --dry-run
parabola tick --no-push
```

`--dry-run` only prints what it would do. `--no-push` does the work for real but keeps it on this machine: no push, no pull request, no review comment.

The job runs as you, with your Claude, Codex and GitHub sign-ins. If one of them expires, ticks fail and say so in the log, and the app's setup shows which one.
