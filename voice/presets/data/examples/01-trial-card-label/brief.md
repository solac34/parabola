# Brief: T-0101 Label the trial conversion card on Growth Overview D7, the window it counts

You are working in `example-data` on branch `task/T-0101-trial-card-label`. Read this file fully before touching anything. The human version of this task is `task.md` next to it.

## Goal

The trial conversion card on Growth Overview names the window its query counts, 7 days.

## Read first

- `src/components/overview/KpiCards.tsx`, the `trial_to_paid` entry of `CARDS`: `label` and `tooltip`.
- `src/server/overview/kpis.ts`, `trialToPaidRate`. `CONVERSION_WINDOW_DAYS` is 7 since `9c41e7a2b` (14 Oct 2026). Read it to confirm, do not change it.

## In scope

- `label`: "Trial to paid D3" becomes "Trial to paid D7".
- `tooltip`: "Share of trials that paid within 3 days of trial start" becomes "Share of trials that paid within 7 days of trial start".

## Out of scope

- `trialToPaidRate` and `CONVERSION_WINDOW_DAYS`. The query is right.
- The Experiments page. It already says D7.
- Every other card on Growth Overview.

## Constraints

- The value must not move. Leafwise iOS, trials started 2-8 Nov 2026, reads 41.8% before and after.

## Acceptance criteria

1. `KpiCards.tsx` has no "D3" and no "3 days" left in the `trial_to_paid` entry.
2. The diff touches `KpiCards.tsx` only.
3. Lint and type check pass.

## Verify

```bash
npm run lint
npm run typecheck
grep -n "Trial to paid" src/components/overview/KpiCards.tsx
```

## Report back

Finish with a short report: what you changed, what you checked and how, what you did not check, and anything you noticed that is outside this task. If you hit a question you cannot answer from the repo, stop and write the question instead of guessing.

Update the Outcome section of `task.md` in the same voice as the rest of that file.
