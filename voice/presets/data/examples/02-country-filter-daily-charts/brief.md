# Brief: T-0102 Paid Acquisition: the daily charts follow the Country filter

You are working in `example-data` on branch `task/T-0102-country-filter-daily-charts`. Read this file fully before touching anything. The human version of this task is `task.md` next to it.

## Goal

Daily installs and Daily spend by network on Paid Acquisition count only the countries picked in the Country filter, and add up to the same totals as the network table above them.

## Read first

- `src/server/acquisition/tables.ts`: `fetchNetworkTable`. This is the reference for how a country filter is applied on this page, the `UPPER(country)` comparison and the Kitebid case included.
- `src/server/acquisition/daily.ts`: `fetchDailyInstalls` and `fetchDailySpend`.
- `src/app/api/acquisition/daily/route.ts`: how the query string is parsed. The CSV buttons call this route with `format=csv`.
- `src/app/(dashboard)/acquisition/DailyInstallsChart.tsx` and `DailySpendChart.tsx`.
- Source tables in BigQuery: `ads.attributed_installs` (`country_code`, upper case) and `ads.network_spend_daily` (`country`, lower case, null for every Kitebid row).

## In scope

- `route.ts`: read `countries` and pass it to both queries.
- `fetchDailyInstalls`: filter on `country_code` when countries are given.
- `fetchDailySpend`: filter on `UPPER(country)` when countries are given. Kitebid rows have a null country and drop out under a filter. Return a flag that says so.
- `DailySpendChart.tsx`: when the flag is set, show "No country split" for Kitebid under the chart, with the same wording as the table.

## Out of scope

- The network table and the campaign table. They already follow the filter.
- How Kitebid reports spend. We don't split it by country ourselves.
- Every other filter on the page.

## Constraints

- Pass countries as a query parameter, `IN UNNEST(@countries)`, as `tables.ts` does. Never build them into the SQL string.
- An empty or missing `countries` means no filter. The result must be identical to today's.

## Acceptance criteria

1. Nightjar Android, US, 16-22 Nov 2026: Daily installs sums to 9,874 and Daily spend by network to $38,420, equal to `fetchNetworkTable` for the same input.
2. Same app and week with no country: 48,210 installs and $112,960, equal to the output before this change.
3. Under a country filter the spend chart has no Kitebid series and shows the note.
4. The CSV download of each chart matches the chart for the same filters.

## Verify

```bash
npm run lint
npm run typecheck
npm test
```

Criteria 1, 2 and 4 need BigQuery. If you have no access from the worktree, say so in the report and leave them for the reviewer.

## Report back

Finish with a short report: what you changed, what you checked and how, what you did not check, and anything you noticed that is outside this task. If you hit a question you cannot answer from the repo, stop and write the question instead of guessing.

Update the Outcome section of `task.md` in the same voice as the rest of that file.
