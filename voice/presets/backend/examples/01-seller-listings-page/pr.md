# Seller listings read one page from Postgres instead of every row

`GET /v1/sellers/{id}/listings` answered 412 of 22,900 requests with a 504 from 9 to 15 Nov 2026, all from the 11 sellers with more than 20,000 listings. The handler loaded every listing of the seller through `ListingStore.BySeller` and cut the page out in Go. For 61,400 listings that took longer than the load balancer's 10 s.

The page is now cut in SQL. `PageBySeller` reads `per_page` rows with `LIMIT` and `OFFSET` on `listings_seller_created_idx`, and `CountBySeller` gives the total. Same request, same response, same order.

`BySeller` stays for the nightly export, which needs every row.

Checked on a local database seeded with 61,400 listings for one seller: page 1 in 41 ms, the last page (1,228) in 180 ms, against 12.8 s for the old handler. `EXPLAIN` shows an index scan for both queries. The handler test compares old and new for a 300-listing seller, page by page.

Not measured in production. The number to look at after deploy is the 504 count on this endpoint, 412 in the week before.

Task: `docs/tasks/T-0201-seller-listings-page/task.md`
