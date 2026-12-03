---
title: 'Changelog 1.18.0: Where Your Month Is Heading'
description: 'The statistics charts now estimate the part of the period that has not happened yet: hatched bars next to the recorded ones, a projected total, and a Balance tab that shows where your savings are heading.'
pubDate: 2026-12-03
---

**Changelog 1.18.0**

Until now the statistics charts only knew about money that had already been recorded. Weeks you had not reached yet were bars at zero, so on the 8th of the month a month with three weeks behind it and one ahead looked like a cheap month — when in fact most of it had not happened yet.

Oinkoin now estimates that missing part and draws it as a **hatched segment** on top of each bar, so an estimate can never be mistaken for money you spent.

## What you see

- The bars of future weeks and months get a **faded, striped** segment stacked on top of what is already recorded.
- The card above the chart gains a **Forecast** line: where the whole period is heading, recorded amounts included.
- Tap a bar and the card describes *that* bar: how much it already holds and where it is heading.
- If you tap a bar that is only an estimate — a week that has not started, or a month that has not arrived — the estimate itself becomes the big number, marked with the same small striped square, instead of a meaningless zero.

## A simple example

Say it is the 10th of the month and you have recorded **620 €** of expenses so far. Over the last year your months have averaged around **1.150 €**.

Oinkoin looks at the same weeks of previous months, sees that the middle of the month is usually calm for you, and estimates the **21 days that are left** at roughly **540 €**. The bar for the current month then reads 620 € of solid colour, 540 € of stripes, and the card says:

> Forecast: 1.160 €

That is not a promise. It answers one question — *if this month behaves like my recent ones, where do I land?* — so you can compare it with what you budgeted.

## What it does not guess

An estimate is only as good as the pattern behind it.

- **Known money stays known.** A rent dated the 28th, a subscription, a salary you already scheduled: those are added exactly, not statistically. A 600 € rent costs 600 €, not "about 600 €". If it falls on a day that has not happened yet, it appears inside the estimate but at its real amount.
- **Surprises stay surprises.** A laptop, a car repair, a thirteenth salary: no model can see them coming. They will push you past the forecast, and that is the honest outcome — the next forecast learns from them.
- **Income needs a pattern.** If your salary lands at the end of every month, the income projection will be accurate. If your income is irregular, read it with more caution.

## When the month starts hot

The estimate is not nailed to your yearly average. If the first week of this month cost **220 €** when it usually costs 80 €, the projection for the rest of the month goes up too — not as if that week repeated four times, but enough to reflect that this month is running high. A single large purchase, capped, cannot turn the whole month into an outlier.

## The Balance tab

The Balance tab projects as well, and it is derived rather than estimated twice: for each bar, the estimated income is subtracted from the estimated expenses. Because the two are netted *per bar*, you can see a month where every week is negative and the salary at the end turns the total positive — something a single number for the month would hide.

## How it decides, in one paragraph

For each bar Oinkoin takes the median of the same period in your recent history — the same week of the month, or the same month of previous years — and adjusts it by how the current period is running. Median rather than average, so that one anomalous month cannot decide the next twelve. Recurring movements are projected forward from their cadence. All of it runs on your phone, on your own data: no account, no server, no analytics.

## Turning it off

Settings → Statistics → **Show statistics forecast**. With it off, the charts go back to showing recorded money only.

Available in 1.18.0 on Android, F-Droid, Linux and Windows.
