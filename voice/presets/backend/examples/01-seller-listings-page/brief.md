# Brief: T-0201 Seller listings read one page from Postgres instead of every row

You are working in `example-backend` on branch `task/T-0201-seller-listings-page`. Read this file fully before touching anything. The human version of this task is `task.md` next to it.

## Goal

`GET /v1/sellers/{id}/listings` reads one page of listings from Postgres instead of all of them. The response stays the same as before for any seller, page and status filter.

## Read first

- `internal/api/listings.go`: `listSellerListings`. It parses `page`, `per_page` and `status`, calls the store, slices `all[offset:end]` and sets `total` to `len(all)`.
- `internal/store/listings.go`: `ListingStore.BySeller`. The SQL has `ORDER BY created_at DESC, id DESC` and no `LIMIT`.
- `migrations/0112_listings_seller_idx.sql`: the index `listings_seller_created_idx` on `(seller_id, created_at DESC, id DESC)`.
- `jobs/export_listings.go`: the other caller of `BySeller`.

## In scope

- New `ListingStore.PageBySeller(ctx, sellerID, status, limit, offset)` with `LIMIT` and `OFFSET` in the SQL, same `ORDER BY`, same columns.
- New `ListingStore.CountBySeller(ctx, sellerID, status)`.
- `listSellerListings` calls the two and no longer slices in Go.

## Out of scope

- `BySeller` and `jobs/export_listings.go`. The export needs every row and runs outside the request path.
- Cursor pagination. It would change the contract for API clients.
- The response shape, field names and defaults (`per_page` 50, at most 200).

## Constraints

- A page past the end returns an empty `items` and the right `total`, as today. Not a 404.
- An empty `status` means every status. Keep the filters the old code applied, including `deleted_at IS NULL`.
- Both queries must use `listings_seller_created_idx`. Check with `EXPLAIN` on the local database. A sequential scan on `listings` is a failure.

## Acceptance criteria

1. For a seller with 300 listings, pages 1 to 6 at `per_page=50` return the same items, order and `total` as the old handler.
2. For a seller with 61,400 listings, page 1 and page 1,228 each return in under 500 ms on the local database.
3. `page=2000` for that seller returns `items: []` and `total: 61400`.
4. `EXPLAIN` for both queries shows an index scan on `listings_seller_created_idx`.

## Verify

```bash
make db-up
go run ./cmd/seed-listings --seller 9001 --count 61400
go test ./internal/api/... ./internal/store/...
go vet ./...
```

`internal/api/listings_test.go` already has a fixture for a small seller. Add the page by page comparison with the old behaviour there. Production latency can't be measured from the worktree, say so in the report.

## Report back

Finish with a short report: what you changed, what you checked and how, what you did not check, and anything you noticed that is outside this task. If you hit a question you cannot answer from the repo, stop and write the question instead of guessing.

Update the Outcome section of `task.md` in the same voice as the rest of that file.
