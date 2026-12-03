# Parabola

A Mac task app with an automation behind it. You write a task the way you'd say it, in a line or two and in any language. Parabola reads your repos, writes a doc for you and a brief for the agent, and decides how hard the work is on a scale from 1 to 7. Small tasks are done by Claude or Codex in a branch of their own and come back as pull requests. Bigger ones wait for your approval, and the other vendor reviews every change before you see it.

Everything runs on your Mac, through the command line tools you already use. Parabola never sees a password.

## What you need

1. A Mac on macOS 14 or newer.
2. Xcode, from the App Store. Open it once and accept its license, or run `sudo xcodebuild -license`.
3. Claude Code 2.1.280 or newer, signed in with a Claude plan. Install it with [Anthropic's setup guide](https://code.claude.com/docs/en/setup).
4. Optional: the [Codex CLI](https://developers.openai.com/codex/cli), signed in with ChatGPT. Codex reviews what Claude wrote and takes small tasks when Claude is busy. Without it, Claude reviews its own work in a separate session.
5. Optional: GitHub's [`gh`](https://cli.github.com), signed in. It pushes task branches and opens the pull requests. Without it, runs stay on your Mac.

With [Homebrew](https://brew.sh) the last one is `brew install gh`.

## Install

Clone the repo where you keep your code and build the app:

```bash
git clone https://github.com/solac34/parabola.git
cd parabola
scripts/build-app.sh
open build/Parabola.app
```

The build takes a minute or two the first time. The app remembers which folder it was built from and keeps its data there, so leave the repo where it is. You can drag `build/Parabola.app` to Applications if you like.

The first time it opens, macOS may ask whether Parabola can use your Documents folder. Say yes, it reads your tasks and repos from there.

## Setup

The first start goes through a short setup. You can run it again any time from the Parabola menu, with Set Up Parabola.

1. Connect your tools. Each one shows whether it is installed and signed in. Sign in opens the tool's own login in Terminal, and the page turns green on its own when you're done. Claude is required, Codex and GitHub are optional.
2. How should it sound. Pick the voice the docs, pull requests and reviews are written in. Data team and Backend team come with the app. Add a line in your own words if you want something on top, like "short sentences, no marketing words".
3. Add your projects. A project is the repos that change together, a dashboard and the service behind it for example. Add repos from your GitHub folder, and Parabola reads their remote, default branch and lint and test commands.
4. Run it every hour. Off by default. When it's on, Parabola triages new tasks at the top of every hour and starts what is ready. Up to level 3 starts on its own, anything above waits for you.

## Using it

Option Space opens a new task from any app. Write what's wrong or what you want, pick a project and a priority, and add it to the inbox. A good request names where the problem is, what looks wrong, and how you'd check it's fixed. Triage asks fewer questions when it has all three.

From there a task moves on its own and only stops when it needs you:

1. Triage reads the repos and writes two docs. Task is for you and your team. Agent brief is the exact instructions the agent works from.
2. If something can't be decided from the code, triage asks. Each question comes with suggested answers, and you answer with one click or in your own words.
3. Levels 1 to 3 start on their own. For anything higher you see the level, the model it would run on and a one-line reason, and you approve it or change the level first.
4. The run happens in a git worktree, so your own checkout is never touched. It ends in a pull request, in every repo of the project that changed.
5. The other vendor reviews it. Send back with the review gives the agent another pass with the review in its brief. Merging is always yours, on GitHub.

The arc in the menu bar shows how many tasks wait on you. Any task can also be opened as a Linear card, already filled in, for you to save in Linear.

## The command line

The app has the `parabola` command inside it. To use it in a terminal, link it into a folder on your PATH. From the repo folder:

```bash
mkdir -p ~/.local/bin
ln -s "$PWD/build/Parabola.app/Contents/Resources/bin/parabola" ~/.local/bin/parabola
```

If `parabola` isn't found after that, add `export PATH="$HOME/.local/bin:$PATH"` to your `~/.zshrc`.

Run these from the repo folder, or pass `--root` with its path:

```bash
parabola list
parabola new --project web-dashboard --title "Plan name missing on the invoice email" --request "faturada plan adı yok"
parabola triage T-0001
parabola questions T-0001
parabola approve T-0001
parabola run T-0001 --no-push
parabola tick --dry-run
parabola voice
parabola automation status
```

`--no-push` and `--dry-run` keep everything on your Mac, which is the way to try it on a real repo the first time. `parabola --help` lists every command.

## Where your data lives

Nothing personal is committed. The repo ships an example of each file, and your own stay in ignored files next to them:

| What | Yours, never committed | Example in the repo |
| --- | --- | --- |
| Projects, sections, settings | `state/parabola.sqlite` | `config/projects.example.yaml` |
| Tasks | `tasks/` | |
| The voice in use | `state/voice/` | `voice/presets/` |
| Your own voice cases | `state/voice-library/` | `voice/presets/*/examples/` |
| Routing eval cases | `evals/routing/cases.yaml` | `evals/routing/cases.example.yaml` |

## Your own voice

The presets are a starting point. If your team writes in its own way, give Parabola a few real cases. Make a folder `state/voice-library/<name>/` with a `profile.md` and an `examples/` folder, in the same shape as `voice/presets/data/`. Each example is one task with its `task.md`, `brief.md`, `pr.md` and `review.md`. Your library shows up as a card in setup, and `parabola voice library:<name>` switches to it from the terminal.

## Levels

Triage picks the level, and `config/levels.yaml` decides which model and effort each level gets. Change a model there and nothing else needs to change.

| Level | Kind of work | Runs on |
| --- | --- | --- |
| 1 | One file, no decision | Sonnet, medium effort |
| 2 | Small and clear | Sonnet, high effort |
| 3 | Several files on a pattern the repo already has | Opus, medium effort |
| 4 | A design decision inside one repo | Opus, high effort |
| 5 | Risky or cross-cutting | Opus, extra high effort, plan first |
| 6 | Too big for one agent | Fable leads, Opus workers |
| 7 | The shape of the answer isn't known yet | Fable leads, you approve its plan first |

A task that touches production data or money is level 5 at least, and one that calls an outside API or can't be undone is level 4 at least, so neither ever starts on its own.

## When something doesn't work

1. Option Space does nothing. Another app may own the shortcut, Raycast and Alfred often do. Use the + in the window, or free the shortcut in that app.
2. Setup says Claude is too old. Press Update, or run `claude update`.
3. A run fails right away. Open the task's History tab, the reason is on the failed step. The full log of every run is in the task's `runs/` folder.
4. Nothing happens at the top of the hour. Check `parabola automation status`, and the log at `~/Library/Logs/Parabola/tick.log`. A sign-in that expired shows up there first.
5. The app can't see your tasks. Allow Parabola in System Settings, Privacy and Security, Files and Folders.

## Updating

```bash
git pull
scripts/build-app.sh
```

Your data isn't touched by an update. If the app was open, quit it and open the new build, and macOS may ask for the Documents folder once more.

## Uninstalling

Turn the hourly run off first, then delete the app. Delete the `state/` and `tasks/` folders too if you want your data gone.

```bash
parabola automation off
```

## Working on Parabola

`AGENTS.md` is the map of the repo, for people and agents alike. The rules for how a task moves are in `spec/`, the voice in `voice/style-guide.md`.

```bash
swift build
swift test
swift run ParabolaApp --snapshot /tmp/parabola-snapshots
```

The last one renders the app's screens in light and dark to PNG files, with made-up tasks, so a layout can be checked without clicking through it.

## License

Parabola is under the [PolyForm Strict License 1.0.0](LICENSE.md). You can build it and use it for your own noncommercial work. You can't sell it, use it for a business, share copies of it or publish a changed version. If you want to do something the license doesn't cover, ask first.
