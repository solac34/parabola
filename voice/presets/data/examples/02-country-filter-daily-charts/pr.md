# Paid Acquisition: the daily charts follow the Country filter

The two charts on Paid Acquisition ignored the Country filter. Nightjar Android, US, 16-22 Nov 2026: the network table showed 9,874 installs and $38,420 spend, while Daily installs and Daily spend by network added up to 48,210 and $112,960, the worldwide numbers. The page sent `countries` and `/api/acquisition/daily` dropped it.

The route now reads `countries`, and both chart queries in `src/server/acquisition/daily.ts` filter on it through a query parameter, as the table queries do.

Two details. Country codes are lower case in `ads.network_spend_daily`, so the spend query compares on `UPPER(country)`, like the table. Kitebid reports spend without a country, so under a country filter it has no series in the spend chart, and the chart shows the table's "No country split" note. Kitebid's installs carry a country and stay in the installs chart.

The CSV download under each chart calls the same route and follows. With no country picked nothing moves.

Checked on Nightjar Android, 16-22 Nov: with US the charts add up to 9,874 installs and $38,420, the same as the table. With no country they show 48,210 and $112,960, as before. `npm run lint`, `typecheck` and `test` are clean.

Task: `docs/tasks/T-0102-country-filter-daily-charts/task.md`
