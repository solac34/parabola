# Routing eval

Checks whether triage puts a task at the level you would. Run it before trusting the hourly tick with your repos, so the rubric in `prompts/triage.md` is tuned on your own work instead of on opinions.

## The set

`cases.yaml` holds changes you already shipped in one project, from a one-line fix to a large feature. Each case has the request as a short note and the commit the repo was at before the work. It stays out of git, because it describes your code. `cases.example.yaml` shows the format.

## Labelling

Fill in `expected_level` and `expected_flags` for every case. Go by what the work actually took, not by the diff size. The levels are in `config/levels.yaml`, the flags in `prompts/triage.md`. Use `note` when a level was a close call, those are the cases the rubric learns most from.

## Running it

```bash
python3 evals/routing/run.py run --out <a folder outside the repo>
python3 evals/routing/run.py score --out <the same folder>
```

For each case the runner checks the repo out at `base` in a throwaway clone, hands triage the request, and records the level, the flags, and whether it asked questions. Each case is one triage run on the model in `config/levels.yaml`, so it costs real usage.

## What we look at

1. Wrong side of the auto-run line. You said 4 or higher, triage said 3 or lower. This is the one that matters, because the task would have started without approval. The target is zero.
2. Missed risk flag. You flagged `money` or `production_data` and triage did not.
3. Off by two or more levels in either direction.
4. Exact match and within-one-level rates, for the trend only.
5. Questions. For each case where triage stopped to ask, was it a question you would have wanted to be asked?

A miss is fixed in the rubric, not by adding the case to the prompt as an example.
