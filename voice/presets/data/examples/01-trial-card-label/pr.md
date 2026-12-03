# Label the trial conversion card on Growth Overview D7, the window it counts

The "Trial to paid D3" card on Growth Overview has counted conversions within 7 days of trial start since 14 Oct 2026 (`9c41e7a2b`), when both apps moved to a 7-day trial. Its label and tooltip kept saying 3 days. Leafwise iOS, trials started 2-8 Nov: the card read 41.8% under D3, and Experiments read the same 41.8% under D7.

The label and the tooltip in `KpiCards.tsx` now say D7. The query is untouched, so the value doesn't move.

Checked on the page: Leafwise iOS, trials started 2-8 Nov, reads "Trial to paid D7" at 41.8%. `npm run lint` and `npm run typecheck` are clean.

Task: `docs/tasks/T-0101-trial-card-label/task.md`
