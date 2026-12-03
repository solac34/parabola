---
id: T-0101
title: Label the trial conversion card on Growth Overview D7, the window it counts
project: example-data
status: done
priority: p3
created: 2026-11-18T09:10:00Z
updated: 2026-11-18T10:05:00Z

level: 1
provisional_level: null
level_reason: A label and a tooltip in one component. The query is right, only the words around it are wrong.
risk_flags: []
self_contained: true
repos: []
implementer: claude
reviewer: codex

plan_status: null
branch: task/T-0101-trial-card-label
pr: null
prs: []
questions: []
---

# Label the trial conversion card on Growth Overview D7, the window it counts

The "Trial to paid D3" card on Growth Overview shows 41.8% for Leafwise iOS, trials started 2-8 Nov 2026. Experiments shows the same 41.8% for the same trials, labelled D7. The card is the one that's off. On 14 Oct 2026 both apps moved from a 3-day to a 7-day trial, and `trialToPaidRate` moved its window to 7 days with them (`9c41e7a2b`). A 3-day window would count almost nobody now, because a 7-day trial converts on day 7. The label and the tooltip in `KpiCards.tsx` stayed at 3 days.

We change those two strings to D7 and leave the query alone, so no number on the page moves. It's done when the card reads "Trial to paid D7", its tooltip says "within 7 days of trial start", and the value still matches Experiments.

## Outcome

The card and its tooltip say D7. Leafwise iOS, trials started 2-8 Nov, still reads 41.8%, the same as Experiments.

## Request

> growth overview'daki trial to paid D3 kartı experiments'teki D7 ile birebir aynı, ikisi de %41.8. label mı yanlış query mi bi bakalım
