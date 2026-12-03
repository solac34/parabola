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

## Run now

A ready task doesn't have to wait for the top of the hour. The Run now button in the app starts `parabola tick --task <id>`, which runs that one task and its review right away, the same way step 4 would. It is a process of its own, so quitting the app doesn't stop it, and it writes to the same log.

Run now and the hourly tick take the same lock, `tasks/.tick.lock`. A tick that comes round while a Run now is still working sees the lock and leaves everything for the next hour. Without the lock it would find the task in `running`, take it for a run that was cut off and mark it failed. Run now refuses to start while a tick holds the lock.

You asked for it, so the daily auto-run budget doesn't hold Run now back, the same as a task you approved by hand. The run still counts toward the day's total. It works with the hourly tick off as well.

## Try it first

```bash
parabola tick --dry-run
parabola tick --no-push
```

`--dry-run` only prints what it would do. `--no-push` does the work for real but keeps it on this machine: no push, no pull request, no review comment.

The job runs as you, with your Claude, Codex and GitHub sign-ins. If one of them expires, ticks fail and say so in the log, and the app's setup shows which one.
