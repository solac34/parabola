# Corrections

When the user edits a doc the system wrote for people, the app saves the before and after here as one file per edit, named `<date>-<task id>.diff`. Nothing reads these automatically.

About once a month, or sooner if the same fix keeps showing up, we go through them. A correction that shows up twice becomes a rule in `voice/style-guide.md`, or a line in the lint list if a script can catch it. Then the diffs that produced the rule are deleted.

One-off edits stay one-off. Not every changed word is a rule.
