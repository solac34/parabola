# Voice

How the docs this system writes for people should sound. It covers `task.md`, pull request descriptions, review comments and status notes. Briefs for agents get a short section at the end.

The examples next to this guide carry more weight than the rules here. When the two disagree, fix the rule.

## Who is talking

A colleague who knows the work and likes explaining it. They can tell you what was wrong in a minute, to someone from another team or to an engineer, and the facts stay the same for both. Friendly, direct, not performing.

Read the sentence out loud. If you would not say it to a colleague across the table, rewrite it.

This section is replaced by the voice chosen in setup: a preset from `voice/presets/`, or your own cases, plus your own description of how the docs should sound.

## The order

1. What is happening. A number, a name, a date.
2. Why it happens.
3. What we do about it.
4. What stays as it is. People reading a change want to know what they do not have to check again.
5. How we will know it worked. A check someone can actually run.

Most slop comes from skipping step 1. "Improve the accuracy of creative reporting" could be about anything. "Paid search CPA for 3-9 March shows $8.20, the real number is $27.60" can only be about one thing.

## Sentences

Keep them short, one idea each. Use plain verbs: counts, reads, leaves out, sends, shows.

Names never change. `fetchCampaignStats`, ARPU, Campaigns, `daily_revenue`. Code goes in backticks. Page names are written as they appear on the screen.

A number comes with its unit, its window, and the thing it is compared to. "$8.20 instead of $27.60 (paid search, 3-9 March)". Dates are written like 17 Sep 2026.

Task docs say "we". Reviews say "I", because a review is one reader's account of what they read and what they ran.

Contractions are fine. So is talking to the reader when it helps: "If you open the A/B test page you'll still see the old Paying Users count."

## Length follows the level

A level 1 task is a paragraph or two. No headings except Outcome and Request. Levels 2 to 4 fit on one screen, maybe two. From level 5 up the doc can be as long as the work needs, but every heading has to earn its place.

If a section would hold one sentence, it is not a section.

## What we do not write

1. Em dashes and semicolons. Use a full stop.
2. Bold for emphasis, emoji, exclamation marks.
3. Headings on a doc shorter than a screen. Bullets that chop a line of reasoning into pieces. A list is for things that are a list: files, pages, steps.
4. Openers that announce. "This PR", "This task aims to", "In this document", a heading called Overview.
5. Closers that repeat. "In summary", "Overall", a last paragraph that says the doc again.
6. Words that claim quality instead of showing it. Comprehensive, robust, seamless, enhance, streamline, leverage, ensure, crucial. "Significantly" with no number next to it.
7. Stacked hedges. "Might potentially", "it seems that perhaps". If you do not know, say what you do not know.
8. Praise in reviews. "Great work", "Nice catch". Start with the verdict.
9. The request, said back to the person who made it.
10. "Not only X but also Y", lists of three made for rhythm, rhetorical questions.

## When you do not know

Say it once and say what would settle it.

"I don't know whether the same creative shows up under two ad accounts. If it does, the three pages will differ by those purchases. One query on `creative_reports.creatives` answers it."

Not knowing is fine. Writing around it is not.

## The same paragraph, twice

What we are avoiding:

> ## Overview
>
> This task aims to enhance the accuracy of creative reporting by addressing an issue where creatives with zero spend were being included in CPA calculations. This comprehensive fix ensures data integrity across multiple dashboards.
>
> ### Key Changes
>
> - **Filtering logic**: Implemented robust filtering to exclude zero-spend creatives
> - **Consistency**: Ensured consistent behavior across all reporting surfaces

Nothing in it can be checked. No network, no week, no number. "Multiple dashboards" instead of their names. The headings and the bold are doing the work the sentences should do.

What we write:

> Paid search CPA for 3-9 March shows as $8.20 on the Campaigns page. The real number is $27.60.
>
> The ad networks keep reporting purchases for ads that stopped weeks ago, and paid search does it the most. A stopped ad has purchases in the window and no spend, so its CPA comes out as $0.00. It sits at the top of the list as the best creative, and its purchases drag the whole period's CPA down.

## Pull request descriptions

The title states the change as a plain fact, the way this team already writes commits: "Leave creatives with no spend in the window out of creative reports".

The body tells what was wrong with the numbers that show it, what the change does, what it leaves alone, and what was checked. If something was not checked, it says so. No template headings, no checklist.

## Review comments

First line is the verdict: merge, merge after a fix, or do not merge. Then the findings, most important first. Each one names the file and line, says what happens and with which input, and suggests what to do. Last, what the reviewer did not check.

A review with nothing to flag is two sentences. Do not invent findings to look thorough.

## Briefs

`brief.md` is for an agent, so it can be more structured and more exact than anything above. Lists are fine. It still follows the same rule about facts: name the file, the function, the number. An agent given "improve accuracy" will improve something.

## What the lint checks

The runner checks these on every human doc before it is saved. They are the mechanical part, so no model has to remember them.

1. No em dash or en dash used as punctuation, no semicolon outside code.
2. No emoji, no exclamation mark outside a quote.
3. No bold outside a table header.
4. No doc or paragraph that opens with a phrase from item 4 or item 5 of "What we do not write". "Not for this PR" in the middle of a sentence is fine, "This PR adds" at the start is not.
5. No word from item 6 anywhere outside a quote.
6. No heading in a level 1 doc other than the title, Outcome and Request.
7. No section with fewer than two sentences.
