Merge after one fix.

`internal/api/listings.go:61`. The old handler capped `per_page` at 200 right before it sliced the list. That line went out together with the slicing, and nothing caps it now. A request with `per_page=100000` goes straight into `LIMIT`, so one call can read a big seller's whole catalogue again, which is the 504 this change removes. Put the cap back before `PageBySeller` is called.

The rest matches the old behaviour. The order is still `created_at DESC, id DESC`, `deleted_at IS NULL` is in both queries, and a page past the end returns an empty list with the full total. The comparison test walks all six pages of the 300-listing fixture.

What I didn't check. I ran `go test ./internal/api/... ./internal/store/...`. I didn't seed the 61,400 listings, so 41 ms and 180 ms are the author's numbers, and nobody has looked at production latency yet.
