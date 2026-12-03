Merge.

The label and the tooltip are the only lines that changed, and both say 7 days now. `CONVERSION_WINDOW_DAYS` in `src/server/overview/kpis.ts` is 7, so the card says what it counts.

One thing for later, it doesn't block. The window is a single constant for every app. Both apps have a 7-day trial today, so it's right for both. If one of them ever moves to a 14-day trial, the card will undercount it and still say D7.

I read the diff and `kpis.ts`. I didn't open the page.
