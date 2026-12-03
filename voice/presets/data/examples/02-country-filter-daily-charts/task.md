---
id: T-0102
title: "Paid Acquisition: the daily charts follow the Country filter"
project: example-data
status: done
priority: p2
created: 2026-11-24T08:40:00Z
updated: 2026-11-24T13:15:00Z

level: 3
provisional_level: null
level_reason: A filter the page already sends, carried through one route and two chart queries the way the table queries on the same page already do it.
risk_flags: []
self_contained: true
repos: []
implementer: claude
reviewer: codex

plan_status: null
branch: task/T-0102-country-filter-daily-charts
pr: null
prs: []
questions: []
---

# Paid Acquisition: the daily charts follow the Country filter

With Country set to US, the network table on Paid Acquisition shows 9,874 installs and $38,420 spend for Nightjar Android, 16-22 Nov 2026. The two charts under it, Daily installs and Daily spend by network, add up to 48,210 installs and $112,960 for the same week. Those are the worldwide numbers.

The Country filter came in on 21 Oct 2026 and was wired into the tables only. The page sends `countries` with every request, but `/api/acquisition/daily` drops it, and the two chart queries in `src/server/acquisition/daily.ts` have no country condition at all. So anyone reading a country's trend on this page has been reading the whole world's.

## What changes

Both charts follow the Country filter. With US picked, Daily installs adds up to the installs in the network table, and Daily spend by network to its spend. The CSV download under each chart calls the same route, so it follows too.

With no country picked nothing moves. The charts show the same numbers as today.

## How

Two things need care, and the table queries on the same page already handle both.

The spend table stores country codes in lower case and the installs table in upper case. The table queries compare on `UPPER(country)`. The chart queries do the same, or a US filter matches no spend at all.

Kitebid reports spend per campaign, with no country. Under a country filter its spend can't be split, so the network table keeps Kitebid's installs and shows its spend as "No country split". The spend chart leaves Kitebid out under a country filter and shows the same note. Kitebid's installs do have a country, from attribution, so they stay in the installs chart.

## Done when

Nightjar Android, US, 16-22 Nov 2026: Daily installs adds up to 9,874 and Daily spend by network to $38,420, the same as the table. With no country picked the charts show 48,210 installs and $112,960, as before. Under any country filter Kitebid has no line in the spend chart and the note says why.

## Outcome

Both charts and their CSV downloads follow the Country filter. Nightjar Android, US, 16-22 Nov: 9,874 installs and $38,420 in the charts, the same as the table.

## Request

> paid acquisition'da country'de US seçiliyken daily installs chart'ı tüm dünyayı gösteriyor, tablo 9.8k diyor chart 48k. spend chart'ı da aynı. filtreyi chart'lara da bağlayalım
