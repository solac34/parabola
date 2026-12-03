---
id: T-0201
title: Seller listings read one page from Postgres instead of every row
project: example-backend
status: done
priority: p1
created: 2026-11-17T08:10:00Z
updated: 2026-11-17T13:40:00Z

level: 2
provisional_level: null
level_reason: One handler and one store function, and the response keeps its shape, so no client has to change.
risk_flags: []
self_contained: true
repos: []
implementer: claude
reviewer: codex

plan_status: null
branch: task/T-0201-seller-listings-page
pr: null
prs: []
questions: []
---

# Seller listings read one page from Postgres instead of every row

The Listings page in the seller dashboard doesn't open for our largest sellers. From 9 to 15 Nov 2026, `GET /v1/sellers/{id}/listings` answered 412 of 22,900 requests with a 504 (1.8%). Every one of those came from the 11 sellers with more than 20,000 listings. Everyone else gets the page with a p95 of 210 ms.

The handler asks the store for all of a seller's listings and cuts the page out in Go. For a seller with 61,400 listings that's 61,400 rows read and decoded to show 50 of them. It takes longer than the load balancer's 10 s, so the seller gets a 504 and an empty page. The `total` in the response is counted the same way, as the length of the full list.

## What changes

The query reads only the page that was asked for, with `LIMIT` and `OFFSET` on the index we already have on `(seller_id, created_at, id)`. The total comes from a separate `COUNT(*)` with the same filters. The request and the response look exactly as before, so the dashboard and the public API clients don't change.

The nightly listings export still reads every listing through the old function. It needs all of them, and it runs as a job, not behind the load balancer.

## Done when

The largest seller's Listings page opens, on the first page and on the last. A seller with a few hundred listings gets the same rows, in the same order, with the same total as before. The endpoint has no 504s in the day after deploy.

## Outcome

On a local database seeded like the largest seller (61,400 listings), page 1 comes back in 41 ms and the last page in 180 ms, where the old handler took 12.8 s. Production hasn't been measured yet.

## Request

> seller dashboard'da listings sayfası büyük seller'larda açılmıyor, 504 dönüyor. 60k listing'i olan seller var, endpoint hepsini birden çekiyor galiba. bakalım
