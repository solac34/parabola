Merge after the fix. The second point is small and doesn't block.

1. `src/app/api/acquisition/daily/route.ts:27`. `countries` is split on commas and nothing is dropped, so `countries=` becomes `[""]`. The page sends exactly that when someone clears the filter (`AcquisitionFilters.tsx:61`). Both chart queries then filter on an empty country code, match no rows, and the charts stay blank until the page is reloaded. The table route drops empty values (`src/app/api/acquisition/table/route.ts:22`), which is why the table doesn't do this. Use the same parse in the daily route.

2. `src/app/(dashboard)/acquisition/DailySpendChart.tsx:52`. The legend is built from the networks in the filter, not from the series that came back. Under a country filter Kitebid has no line but keeps its legend entry, right above the note saying it has no country split. It reads fine once you see the note. Building the legend from the returned series would make the two agree.

What I didn't check. I read the diff and both route files, I didn't run the page or the queries. The 9,874 and $38,420 are the author's numbers.
