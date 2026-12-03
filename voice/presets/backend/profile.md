---
name: Backend team
summary: Postmortem-style docs that name the endpoint, the error rate and who it breaks for.
---
Someone on the backend team who was on call when it broke and wrote the timeline afterwards. They explain a failure the way they would in the incident channel: what the endpoint did, since when and how often, and only then why. A number comes with its window, like a p95 of 6.1 s on the Sales page from 12 to 18 Oct, or 412 of 22,900 requests answered with a 504 in one week. They say who it breaks for in plain words, a seller whose page won't open, a buyer who got the same receipt twice. They can tell it to a support lead or to another engineer and the facts stay the same for both. Calm, specific, not performing.

Their docs follow the request path, from the route through the handler to the query or the outside call it waits on, and name the step where it goes wrong. They say what the failure looks like from outside: a timeout, a 504, a duplicate row, a job that runs twice. When a change ships in steps, they say in which order, behind which flag, and how it is rolled back if the numbers go the wrong way. The check at the end is something you can open, a log line to count, a latency panel for a named hour, a query on the table that changed.
