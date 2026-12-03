# Statistics forecast

The statistics bar chart can estimate the part of the displayed period that has
not happened yet: the remaining weeks of the current month, the remaining months
of the year, the remaining days of the week. Estimates are drawn as a separate
segment on top of the recorded amount, with an 80% range.

This document explains how it works and how to measure it.

## How it works now

The application ships **a single model**, `PredictionModel`, which degenerates
by interval:

| interval | what it does | why |
|---|---|---|
| day (week view) | pace, or the median of the same day of previous months when the series is sparse | a salary-sized slice every day is nonsense; on a dense series the day of the month carries little signal |
| week (month view) | median of the same position over twelve months, no decay | the shape lives in the position, and a decay across months costs 58 EUR of error per bin |
| month (year view) | weighted analogue across years plus the earlier months of the current year | the best layer where a month has to be believable on its own |
| year | pace | one bin per year: there is no position to compare |

`AverageModel` and `MedianModel` are gone. The first is preserved in
`tool/benchmark-models.dart` as `PaceModel`, because the benchmark needs the
"no shape at all" baseline to keep justifying everything above; the second was a
median of the *days*, a different and worse quantity. The settings entry that let
the user pick between them is removed with them: with one model the choice was a
formality, and a leftover "median" preference from an older version resolves to
the model that exists (covered by a test).

The measured result is unchanged by the consolidation — the code moved, the
numbers did not: 73.0 / 206 (month, expenses), 98.0 / 677 (month, income),
384.1 / 2,558 (year, expenses), 920.6 / 11,628 (year, income).

The package is pure Dart: no Flutter, no `Record`, no database. That is what makes
it testable and runnable from a `dart run` benchmark.

## Why not a neural network

The forecasting problem here is small and awkward:

* a user has a few hundred movements, not millions;
* the horizon is 1-5 bins, not a season ahead;
* daily spending is *intermittent* (about a third of the days are empty) and
  heavy-tailed (a single laptop can be 30% of a year);
* the app must run offline, in Dart, on the UI thread;
* the number must be explainable ("why 640?").

On that kind of data the literature is unambiguous: simple, robust statistical
models win, and any complex model must first beat a `seasonal naive` benchmark
(Hyndman & Athanasopoulos, *Forecasting: Principles and Practice*, ch. 5 and 8).
So the engine is a layered statistical model, not a machine learning pipeline.


Everything below this line is the record of how the design was reached, in the
order it happened. The layers described here no longer exist as separate
models: one of them absorbed the others, and the rest were deleted with the
measurements that justified deleting them. Old names map to current ones as
`SpendingForecaster` -> `ChartForecaster`, `EmaForecasting` -> `PredictionModel`
(`prediction-model.dart`), `AverageModel` -> `PaceModel` in the benchmark only.

The file names in this section are the ones of the time — `variable-forecaster.dart`
and `ema-forecasting.dart` no longer exist. "Where the code lives", at the end of
this document, is the current map.

## History: the layered design that was tried first

| # | Layer | File | What it does |
|---|-------|------|--------------|
| 0 | Recurring projection | `variable-forecaster.dart` | Projects rent, salary and subscriptions forward from their past cadence. This part is *known*, not estimated. |
| 1 | Average | `variable-forecaster.dart` | Winsorized exponentially weighted average of the daily variable spending, at the 95th percentile so one-offs cannot dominate. |
| 1b | Median | `variable-forecaster.dart` | Median of the daily variable spending. Only wins on daily bins, where most days are empty. |
| 2 | Seasonal naive | `forecast-engine.dart` | "The same bin position in the previous cycles", normalised per day. |
| 2b | EmaForecasting | `ema-forecasting.dart` | Weighted median of the same phase in the previous cycles (December 2025 weight 0.6, December 2024 0.36) **plus** the previous bins of the current cycle (November 2026 0.30, October 2026 0.18). Layer 2 only has the first group. |

Plus `weighted`, the inverse-error blend of the layers above.

The final estimate is:

```
forecast(bin) = recurring(bin) + variable(bin)
```

`recurring` is deterministic. `variable` comes from a single layer (or from a
weighted blend), chosen per user by a rolling-origin backtest.

### One model per interval, no race

Each interval uses a fixed model:

| Interval | Model | Why |
|----------|-------|-----|
| Daily bins (week view) | winsorized average | the median day is ~30% of the mean day, so a total built from medians is systematically low (bias -200 EUR per bin vs -116 for the average) |
| Weekly bins (month view) | winsorized average **shaped by position** | the 1-7 bin holds 30-40% of a month (rent, bills, payday), not 7/30 |
| Monthly bins (year view) | EmaForecasting | a year-ahead horizon: same-month analogue plus the recent months |
| Yearly bins | winsorized average | very long horizon, too few observations for anything else |

Racing the layers per user was implemented, measured and removed: it was worse
on the projected total in every view (month 209 vs 209, year 3506 vs 3104,
week 84 vs 68) because eight one-step origins are not enough to pick a winner
reliably. A blend with backtest-derived weights and a per-bin median ensemble
were also tried and removed for the same reason.

### The current bin

The bin that contains "today" is split: days up to today are *recorded*, the
remaining days are *estimated*. Models receive an explicit `ForecastWindow`
(`windowFor(i)`) so the already recorded days are never estimated twice.

## History: choosing the model

`ChartForecaster.backtest` replays the last `backtestBins` complete bins,
forecasting each one using **only** the records that precede it. Ranking uses,
by default, the median absolute error plus a small penalty on systematic bias,
so a layer that is "safe" but 40% low does not win.

The same backtest produces the interval width (`1.4826 * MAD` of the residuals,
scaled by `sqrt(horizon)`) and the confidence badge.

## Reading the numbers

`tool/forecast_benchmark.dart` replays a real backup through the same code path
the UI uses:

```bash
dart run tool/forecast_benchmark.dart <backup.json>
dart run tool/forecast_benchmark.dart <backup.json> --quick --view=year --verbose
```

For every simulated "today" it forecasts the remaining bins and compares them
with what actually happened. `zero (current)` is the previous behaviour (future
bins drawn as zero), so it is the baseline to beat.

Two scenarios are evaluated:

* `app`  - the future recurring movements the app generates are passed in;
* `cold` - only past records are passed, so recurring movements must be inferred.

Identical results in both scenarios are the proof that recurring movements are
not counted twice.

## History: the analogue model against the others

`EmaForecasting` was added after the first benchmark, to test the intuition that
"December 2026 looks like December 2025, and then like November 2026, October
2026, ...". It is the only layer that combines a seasonal analogue with the
recent level of the same cycle.

Measured on the same backup, median absolute error of the **projected total of
the period** (lower is better):

| Layer | Month view (avg 2138) | Year view (avg 26185) |
|-------|-----------------------|------------------------|
| showing zero | 522 | 11620 |
| average (layers 1+3) | **209** | 3453 |
| profile | 226 | 3574 |
| ensemble | 235 | 3927 |
| weighted blend | 241 | 3416 |
| **emaForecasting** | 234 | **3104** |
| engine selection | 238 | 3469 |

Per bin, `emaForecasting` has the best median error on weekly bins (70.7 vs 72.7
of the flat average) and the smallest systematic bias of any statistical layer
(-96 vs -125 in the month view, -789 vs -972 in the year view).

Read it this way:

* on the **year view** it is the best single layer, and the only one that keeps
  a sane total when the level shifts mid-year;
* on the **month view** it is on par with the flat average;
* on **daily bins** it is disabled: "the same day of the month" plus "the
  previous days of this month" is too noisy there and it loses to a flat
  average by ~14%.

It is part of the blend and of the model-selection race, so it is used where it
wins and ignored where it does not.

## Latest results

Measured on a real 6-year backup (3024 expense movements, 33% of days empty,
EUR), full origin grid (651 weekly bins, 126 monthly bins, 1284 daily bins).

The *median* absolute error is the number to look at: the mean is dominated by
the two or three one-off purchases nobody can predict (this user has a
13.550 EUR day).

### Accuracy of the projected total of the period

This is what the user actually reads: "the month will end at X".

| View | Actual average | Showing zero (median error) | Engine (median error) | Typical error on the total |
|------|----------------|-----------------------------|-----------------------|----------------------------|
| Month | 2138 | 522 (24%) | **209** (10%) | -60% |
| Year | 26185 | 11620 (44%) | **3104** (12%) | -73% |
| Week | 492 | 129 (26%) | **68** (14%) | -47% |

Mean absolute error, for reference: month 900 -> 519 (-42%), year
15501 -> 6526 (-58%), week 297 -> 215 (-28%).

### Accuracy of a single bin

| View | Amount to forecast (mean) | Showing zero (median / P90) | Engine (median / P90) |
|------|---------------------------|-----------------------------|-----------------------|
| Month, weekly bins | 307 | 144 / 572 | **73 / 360** |
| Year, monthly bins | 2215 | 1414 / 3002 | **481 / 1914** |
| Week, daily bins | 74 | **10** / 141 | 13 / **102** |

The daily view is the interesting exception: most days are empty, so "zero" is
already a good per-day guess and the engine does not beat its median. It still
wins on the tail (P90) and on the week total, which is what the user acts on.

Notes on that data set:

* the winsorized average is the best single layer on weekly and yearly bins,
  EmaForecasting on monthly bins and the median on daily bins, which is exactly
  the pinned policy;
* the remaining bias is a regime change: monthly spending went from ~1100 to
  ~4000 and back to ~1400 within six years. No model can know that in advance;
* the 80% interval contains the actual value on most complete bins, which is
  what makes the range honest rather than decorative.

## Choosing the model per interval

The obvious idea is that the best model depends on the interval: a weekly bin
and a monthly bin are different problems. It is partly true, and it can be
validated instead of guessed: derive the winner on one half of the history,
then check it on the other half.

The winner on the first half (2021-2023) and its result on the second half
(2024-2026), median absolute error of the projected total:

| View | Winner on 2021-2023 | Winner on 2024-2026 | Stable? |
|------|---------------------|---------------------|---------|
| Month (weekly bins) | `average` (181) | `average` (243) | **yes** |
| Year (monthly bins) | `emaForecasting` (1821) | `profile` (3936), ema 4529 | no |
| Week (daily bins) | `weighted` (53) | `average` (81), weighted 92 | no |

Only the weekly bin keeps its winner. So only weekly bins get a pinned model:
the plain robust average, and the layered race is kept for monthly and daily
bins. Against the per-user race this is worth 194 -> 181 on the first half and
294 -> 243 on the second.

The structural reason matches: a weekly bin is a 7-day sum and the horizon is
1-5 weeks, so the recent level *is* the signal. A monthly bin has a horizon of
up to a year, where the level alone stops being enough; a daily bin is mostly
zeros, where the median still matters. Those two need the race because no layer
wins them consistently.

`ForecastSettings.weekBinSwitchMargin` controls the escape hatch: a finite
value lets another layer take over when it is that much better on the backtest,
`double.infinity` (the default) means "never". The guard exists for a user with
a genuine weekly pattern, which this data does not have.

## Pruning: only what pays for itself

Six layers and two combination schemes were removed after measuring their
marginal contribution: drop it, re-run the benchmark, see what changes. A layer
that costs nothing to remove is noise.

Leave-one-out on the held-out half (2024-2026), median absolute error of the
projected total:

| Removed | Month | Year | Week | Verdict |
|---------|-------|------|------|---------|
| `profile` (average x weekday factors) | 243 | 3954 | **110** | removes noise, improves the week |
| `croston` / `TSB` | 243 | 3954 | 114 | no effect |
| `ensemble` (median of the layers) | 243 | 3954 | 114 | no effect |
| `holtWinters` | 243 | 4145 | 114 | -5% one half, +1% the other: noise |
| `weighted` blend | 243 | 3954 | 114 | no effect once the race is gone |
| `seasonalNaive` | 243 | 4529 | 114 | kept at first, then removed (see below) |

`seasonalNaive` was initially kept because removing it changed what the race
picked and made the yearly total look 15% worse. That justification was wrong:
the effect appeared in only one of the two halves (3007 vs 3007 in the other),
which is what noise looks like. Once the race was replaced by a pinned model
the reason disappeared with it.

Total: about 1.9k lines removed from the engine (4599 -> 2716 including tests),
one forecast ~20% cheaper, and better accuracy on every view.

## Tried and rejected: selecting on the period total

**Hypothesis.** Model selection ranks the layers by the error of a single bin.
The user does not read a single bin, they read the projected total of the
period, and the two are not the same objective: a layer can be accurate per bin
and still drift away from the correct total once the horizon grows.

**What was tried.** A second backtest that replays exactly the user's question:
cut a past cycle in the middle (at 25%, 50% and 75%), forecast the remaining
bins, and compare the sum. Cycles were weighted by recency (0.6 per cycle back)
and the score was blended with the per-bin one.

**Result.** The cycle-level criterion is *worse* than the per-bin one, on every
view. Median absolute error of the projected total:

| Ranking | Month view | Year view | Week view |
|---------|-----------|-----------|-----------|
| per bin only (shipped) | **240** | **3469** | **89** |
| 50% per bin / 50% per cycle | 270 | 3943 | 93 |
| per cycle only | 261 | 4324 | 94 |

**Why.** Two reasons, both structural:

* the cycle backtest has few, highly correlated samples (3 cuts of the same
  month are nearly the same observation), while the per-bin backtest has eight
  independent ones;
* this user's spending is non-stationary, so a cycle three or six periods old is
  a weak witness of the current level. One early variant looked like a win on
  the year view (3104 vs 3469), but it only did so with five cuts over three
  cycles — a configuration picked after looking at the same data. With a fairer
  sample the advantage disappears and reverses.

The code was removed: it doubled the cost of one forecast for no accuracy, and
an unused knob that looks useful is worse than no knob. Only `biasPenalty`
survives (default 0, it makes no consistent difference on this data either).

The lesson worth keeping: **the ranking criterion must be validated on data it
was not tuned on**, exactly like the forecast itself.

## The shape of the period matters more than the level

A flat daily rate is a poor description of a real month. Measured on the
reference history, mean error per bin position (forecast minus actual):

| Bin | Flat rate | Shaped by position |
|-----|-----------|--------------------|
| 1-7 | **-265 EUR** | +42 EUR |
| 8-14 | +152 EUR | +28 EUR |
| 15-21 | -165 EUR | -138 EUR |
| 22-28 | +148 EUR | +14 EUR |
| 29-end | +87 EUR | -3 EUR |
| all | -10 EUR | -12 EUR |

The flat rate compensates an under-forecast of the first bin with an
over-forecast of the others, so the monthly total looks fine while every
individual bar is wrong. The shaped model takes the *per-day* share of each
position from the last months (medians), multiplies it by the expected monthly
total, and normalises with the current month's bin lengths so 28- and 31-day
months both add up.

## Sparse series need their own level

Two bugs found while looking at the income forecast, both invisible on expenses:

* the winsorization cap was the 95th percentile over **all** days. Income arrives
  once a month, so 95% of the days are zero and the cap became zero: the daily
  rate collapsed to 7.5 EUR/day instead of ~190 and every estimate built on it
  was nonsense. On a sparse series the cap is now computed over the active days;
  on a dense series the previous percentile is kept, because that is the one
  tuned on real data.
* the level of a sparse series is not "daily rate x days": a month with a double
  salary inflates the average for months. When fewer than half the days carry a
  value, the level is the **median total of the recent complete cycles**, spread
  over the cycle's days.

A third one, a plain programming error: a local variable named `cycles` shadowed
the cycle-totals object inside the analogue model, so the yearly view fell into
the share branch with a per-day rate and produced numbers in the hundreds of
thousands. Fixed, and the benchmark is the guard that would have caught it.

EmaForecasting is no longer offered on weekly bins: it is a shape model for
monthly bins, and on weekly bins a salary that sometimes lands in the 22-28 bin
and sometimes in 29-end makes the median jump between the two. When the user
forces a model that does not apply to an interval, the engine falls back to the
built-in choice for that interval instead of showing nothing.

Honest limitation: December income still comes out around 4,000 EUR against a
base salary of ~2,700, because two of the last six months contained a 13th/14th
salary. Telling those apart needs the category or recurrence semantics, not
statistics — no model can infer "this month is a double month" from six points.

## Strategies that were measured and rejected

Four statistical alternatives were written, benchmarked, cross-checked on the
personas and deleted, because none of them beat what ships. Their numbers are
kept here so the same idea is not tried twice.

Monthly view (weekly bins): per-bin median error / projected-total median error.

| model | per bin | total |
|---|---|---|
| per-position median (**ships**) | **74.9** | **189** |
| Huber location (M-estimator, k=1.345) | 75.2 | 209 |
| level-corrected median (recent/12-month level ratio) | 96.4 | 239 |
| Theil-Sen slope per position | 72.3 | 194 |
| EmaForecasting (analogue) | 141.2 | 504 |
| per-day normalisation of the 29-end bin | 70.6 | 193 |

Yearly view (monthly bins):

| model | per bin | total |
|---|---|---|
| EmaForecasting (**ships**) | **408.6** | **2,558** |
| level-corrected median | 509.4 | 2,454 |
| Huber location | 533.2 | 2,489 |
| Theil-Sen slope | 522.3 | 2,711 |
| blend with the flat pace (0.6/0.4) | 424.0 | 3,462 |

It is worth knowing *why* the mean family loses, because the intuition is
reasonable: an expense is not a value that repeats, so why estimate it with a
median? Because the distribution is heavy-tailed. On the reference history two
months sit above 20,000 EUR against a typical 1,280, and every mean-family
estimator is pulled by them:

| per-position estimator | per-bin MedAE | total MedAE | total bias |
|---|---|---|---|
| median (**ships**) | **74.9** | **189** | -406 |
| 20% trimmed mean | 78.4 | 205 | -368 |
| winsorized mean (10%) | 79.4 | 215 | -345 |
| mean | 93.7 | 336 | -74 |
| mean of the per-cycle medians | 72.6 | 237 | -579 |
| mean of the per-cycle sums, each day clamped at the cycle's p90 | 72.6 | 196 | -422 |

Two of those rows come from a better-sounding idea: *median inside each
interval, mean across intervals* — robustness where the outlier lives, magnitude
where the level lives. Taken literally it collapses (December 797 EUR against a
recent pace of 1,173-1,205), and the reason is worth writing down: **half the
days of a week are empty, so the median day of a week is near zero**, and
multiplying it by seven does not bring back the money spent on the other days.
Repaired by *clamping* the anomalous day instead of deleting it — sum each
cycle's days after capping them at that cycle's 90th percentile, then average —
it works and is a wash: per-bin error 72.6 against 74.9, projected-total error
196 against 189, December 1,118 against 1,234. Nothing to justify the extra
machinery.

The mean is nearly unbiased (-74) and much worse in error: being right on
average about a skewed quantity means being far off in most months. And the
bias of the median is not an underestimate of spending — the sum of the
per-position medians reproduces the **median month** almost exactly (1,311
against 1,283 on the reference history). It is simply below the *mean* month
(1,532), which is inflated by the two outlier months. A calibration that scales
the median shape up to the trimmed mean of the cycle totals was measured too:
it halves the bias (-406 -> -264) and costs 26% of the error (189 -> 238).

### Seasonal naive times a year-over-year factor

"Roughly what I spent last year in this period, times a factor obtained by
comparing the last months of this year with the same months of last year (like
inflation)" was implemented in full, with the fallback ladder the idea needs
(year-earlier period x factor → previous cycle x factor → pace), measured and
deleted:

| configuration | per-bin error | projected-total error |
|---|---|---|
| shipped median / EmaForecasting | 74.9 / 408.6 | 189 / 2,558 |
| factor from the last 3 months | 103.6 / 854.1 | 259 / 6,426 |
| factor from the last 12 months, clamped [0.6, 1.6] | 103.6 / 619.1 | 249 / 6,196 |
| factor from the last 12 months, clamped [0.5, 2.0] | 103.6 / 778.8 | 254 / 6,980 |

The failure is in the premise, not the code: **there is no single factor in this
history**. The month-over-month ratios run from 0.06 to 1.77, so their median
(0.56) describes the year and not December. Deciding on the last three months
gives 0.11, because the two anomalous months of autumn 2025 sit in the window.

And the multiplication has a second problem: it scales a base that is *already*
at the new level. December 2025 cost 1,356 EUR, in line with the 2026 median
month of 1,327, so multiplying it by 0.56 predicts 759 EUR against a recent pace
of 1,173-1,205. In the years where the level doubles the same rule over-predicts
— measured bias +3,588 EUR on the yearly view.

**Rebuilt with all the years, it gets much closer.** The obvious repair is to
take the seasonal index as a median over *every* complete year (so one anomalous
year cannot set it) and the level from the recent months, instead of multiplying
one year by one factor:

| configuration | per-bin error | projected-total error |
|---|---|---|
| shipped (month / year view) | 74.9 / 408.6 | 189 / 2,558 |
| index from all years, level = last 3 months | 100.8 / 472.8 | 263 / 3,812 |
| index from all years, level = last 6 months | 96.3 / 409.0 | 232 / 3,714 |
| index from all years, level = last 12 months | 76.6 / 428.7 | 207 / 4,012 |

That is a large step from 6,196 to 4,012 on the yearly view, so the diagnosis was
right: the single-year factor was inheriting the anomalies of that year. It still
does not win, and the reason is worth stating — **the shipped model already is
this model, without the split.** A per-position median over twelve months equals
the median level times the median index, computed in one step, so it cannot
accumulate the two approximation errors separately. On December the two agree
within 30 EUR (1,234 against 1,205, with October 1,205 and November 1,173 actual).

What survives of the idea is the seasonal structure, and that is already what
EmaForecasting does: it compares the target with the same period of previous
years, and it uses several years with weights instead of one year times a single
number, which is what makes it survive a level that moves unevenly.

Four more lessons, each of which cost a wrong decision somewhere:

1. **Huber sits on top of the median.** Discarding the magnitude costs nothing
   here: the two estimators agree to within 0.4%. The median is not leaving
   information on the table, so there is no reason to complicate it.
2. **Per-bin and total metrics disagree systematically.** Analogues win per bin,
   level models win on the total (2,454 against 2,558). Optimising one quietly
   breaks the other, and both are on screen.
3. **The personas are what kill the tempting winner.** The level-corrected
   median was the best model on the real history and the worst of all on a user
   whose spending grows: 8,415 EUR against 2,286 for the plain pace. A win on
   one history is not a win.
4. **The benchmark only holds expenses.** The per-day normalisation of the
   29-end bin looked like a win (74.9 -> 70.6 per bin) and inflated the income
   estimate by 27% (2,848 -> 3,432), because a salary does not scale with the
   number of days in its bin. Every change has to be re-read on the income view
   by hand before shipping.

## How the two constants were chosen

Both models expose their weights so the sweeps below can be re-run with
`tool/forecast_benchmark.dart --ema=` and `--avg=`; `tool/forecast_personas.dart
--ema=` checks that a win on one real history is not a loss on synthetic ones.

**EmaForecasting, yearly view** (typical error on the projected total, per-bin
error in brackets), reference backup:

| cycleDecay / sameCycle / cycles / recent | typical | per-bin |
|---|---|---|
| 0.6 / 0.5 / 3 / 6 (previous default) | 3,065 | 486 |
| 0.6 / 0.8 / 3 / 12 | 2,558 | 384 |
| 0.65 / 0.8 / 3 / 8 (**current**) | **2,558** | **409** |

Two findings: the weight of the bins of the *current* cycle matters more than
the decay across years (0.5 -> 0.8), which is what a user whose level has moved
needs; and looking further back in the same cycle (6 -> 8-12 bins) helps. The
0.65 step was chosen over 0.6 because it keeps the infected persona at its old
error, where 0.6 with 9 recent bins made it worse.

**AverageModel, monthly view** — the plain median was *not* improved by recency
weighting, which is the opposite of the intuition:

| cycles / recency decay | typical | per-bin |
|---|---|---|
| 12 / 1.0 (**current**) | **189** | 75 |
| 12 / 0.85 | 197 | 72 |
| 6 / 1.0 | 198 | 81 |
| 12 / 0.7 | 234 | 77 |

Robustness wins over recency here: with twelve months the median already
ignores the odd month, and concentrating the weight on the last few months
throws away the months that make the median stable.

## A week with nothing in it is a zero, not a gap

The forecast is built from *how often* a position holds something, so an empty
week has to be in the sample or the model learns from the good months only. That
bug appeared twice:

* **skipping empty bins** when collecting the per-position samples — a position
  empty in seven months out of twelve was estimated from the five that were not,
  which put 1,276 EUR into a week that is normally empty;
* a **`rate <= 0` guard** in the analogue model that treated a legitimate zero
  as "nothing to go on" and fell back to the flat pace — a December with no
  income in the previous years was then forecast at a salary anyway.

Both are tests now. The distinction that has to be kept: a bin *before the first
record* is not a zero, it is "no data yet". The history deliberately starts one
bin early so the seasonal layers have a comparable bin; that phantom bin must be
excluded from the samples, and it is (`forecast-engine.dart`, `historyBins`).
On the reference history it was the only empty bin in the dataset — September
2020, before the first record — and excluding it leaves every measured number
unchanged while making the behaviour correct for a user who really has an empty
month.

With the shares branch gone (it was only reachable on weekly bins, where this
model is not offered), `EmaForecastingModel` lost 58 lines and keeps 8.

## The shape and the level are one number

Weekly bins used to be built in two steps: a level per month (a pace, or a
median of the cycle totals) and a per-position share to distribute it. Two
steps, two ways to be wrong, and the level of a sparse series was the wrong
quantity in the first place: a month with a double salary inflates it for
months.

They are one step now: **the median of the amounts that historically landed in
this same position**. A salary sits in 29-end, so the median there is the salary
and it goes in that bin; a position that is empty in seven months out of twelve
has a median near zero; a bonus month does not move a median.

Measured on the reference backup, per-bin error for the month view falls from
77.9 to 74.9 median and the projected total from 220 to 189, and December comes
out at 1,234 EUR against a median month of 1,283 and a recent pace of
1,173-1,205.

The one trap, which cost a detour: **an empty bin is data, not a gap**. Skipping
empty bins took the median of only the months that had income in that position,
which put 1,276 EUR into a week that is empty in seven months out of twelve.

Daily bins keep the pace, except for sparse series where a flat rate would
invent a salary-sized slice every day.

## Money already dated in the future is known, not estimated

A record the user put on the 28th (a rent, a planned purchase) is not in
`observed` — that stops at today — so leaving it out of the deterministic part
dropped it from the chart entirely: the bin showed only the statistical pace.
Future-dated records are now added as known amounts, recurring or not.

That exposed the opposite mistake, which was already there for recurring
records: the variable models are fitted on **all** spending, so their estimate
for a bin already contains the rent, and adding the recurring amount on top
counted it twice. The variable part is now scaled by the share of the window
that no known amount covers.

Effect on the reference backup (325 records carry a recurrence id): the yearly
median error improves from 3,104 to 3,065 and the weekly from 73 to 68.

## Tapping a bar that is only an estimate

The tap handler reported the *recorded* amount of the bar, which for a future
bin is 0: the card read "0" next to a bar that visibly reached 1,300. The
recorded part and the estimated part travel as separate arguments now, and a
selected bar with an estimate shows a "Forecast" line under the amount, so the
two numbers add up to the bar.

## Why the analogue loses on weekly bins, and where the repair ends

EmaForecasting is the best layer on monthly bins and twice as bad as the median
on weekly bins (141.2 against 74.9). Three structural reasons, all real:

1. **Group 2 mixes different positions.** On monthly bins the earlier months of
   the same year are comparable with the target month. On weekly bins the
   earlier weeks of the same month are not: the first week holds ~30% of it and
   the third ~13%, so a weighted median over both jumps between the two sizes.
2. **The per-day rate is not comparable with itself.** The 29-end bin holds one
   to three days, so a rent or a salary in it looks two or three times bigger
   from one month to the next.
3. **Three cycles is three months here.** The median of three values is one of
   them, so a single odd month decides.

Repairing all three — raw amounts of the same position over twelve months, and
the current month's pace entering as a **level ratio** instead of as values —
takes the model from 141.2 / 504 to 96.1 / 258, and halves the bias (-406 to
-228). But it does not beat the shipped model, and the reason is the point of
this whole exercise:

| decay / level applied | per-bin | total | bias |
|---|---|---|---|
| 1.0 / none — the shipped estimator | **73.7** | **183** | -445 |
| 1.0 / 30% of the level ratio | 74.0 | 193 | -427 |
| 1.0 / 50% of the level ratio | 75.2 | 213 | -415 |
| 0.85 / 30% | 73.7 | 203 | -368 |
| 0.65 / 30% | 82.1 | 241 | -294 |

With no decay and no level adjustment the repaired analogue **is** the shipped
per-position median (73.7 / 183 against 74.9 / 189 — the same estimator). Every
gram of the analogue's structure that is genuinely different on weekly bins —
the current month's level — buys a smaller bias and pays for it in accuracy:
183 -> 213 at half weight, and a faster decay costs 58 EUR of error on the total.

So on weekly bins there is nothing extra to extract: the analogue collapses into
the median, and the one piece of information it adds is not worth its price. That
is a better answer than "it loses", because it says *why* it cannot win.

## A month that is running hot has to move the projection

A projection that only rises by whatever has already been spent is not useful: if
the first week of the month cost three times the usual, the *rest* of the month
is more likely to be expensive too. Measured on a synthetic month (100 EUR a week
normally): a first week of 300 used to project 586 EUR, with the remainder
estimated at exactly the same 286 as a normal month.

The remainder is now scaled by **how the month is running against the same
positions in previous months** — this month's first week against the first weeks
of the previous twelve — with a weight, because one week is weak evidence:

| weight | month view, expenses | month view, income | first week of 300 |
|---|---|---|---|
| 0 | 74.9 / 189, bias -406 | 98.0 / 657 | 586 EUR |
| **0.3** | **73.0 / 206, bias -357** | **98.0 / 677** | **714 EUR** |
| 0.5 | 79.4 / 227, bias -325 | 98.0 / 685 | 806 EUR |

The price is 9% on the expenses total error — and the per-bin error *improves*
(74.9 -> 73.0) while the bias drops by 12%. The clamp keeps it honest: a week at
three times the usual never turns into a month at three times the usual
(714 instead of 1,200). Compared per position, one completed bin is already
evidence, which matters because the first half of the month is exactly when the
answer is wanted.

Locked by two tests: the remainder must grow by more than 20%, and the month must
not extrapolate the hot week (under 1,000 EUR).

## The shapes that were absorbed, and the ones that were not

The objective is not the same on both views: on the month view only the
**projected total** matters (nobody reads the individual weekly bars), while on
the year view each **monthly bar** has to be believable on its own. That changes
what to optimise, and it changed two decisions.

**The analogue now also serves weekly bins**, in its degenerate form: the median
amount that landed in the same position over twelve months, no decay. With a
decay and with the current month's level injected as a multiplier it was
measurably worse (183 -> 241 and 183 -> 213 on the month total), so the per-bin
median is not a *competing* model any more — it is the weekly branch of the same
one. `AverageModel` is left as the flat winsorized pace (daily and yearly bins),
and `MedianModel` is deleted: a flat median of the *days* is a different and worse
quantity, and it was the option that predicted 39 EUR on a month of income.

**The yearly decay was re-tuned for per-bin error** rather than for the range
total, because that is what the year chart has to get right:

| cycleDecay / sameCycle / cycles / recent | expenses | income |
|---|---|---|
| 0.65 / 0.8 / 3 / 8 (before) | 408.6 / 2,558 | 932.8 / 11,271 |
| 0.60 / 0.8 / 6 / 12 (**now**) | **384.1** / 2,558 | **920.6** / 11,628 |

Per-bin error improves 6% on expenses and 1.3% on income, at 3% on the income
total. Final state, per-bin / projected-total median error:

| view | expenses | income |
|---|---|---|
| week (daily bins) | 28.9 / 73 | 0.0 / 0 |
| month (weekly bins) | 74.9 / 189 | 92.8 / 673 |
| year (monthly bins) | 384.1 / 2,558 | 920.6 / 11,628 |

Every view is now served by one of two layers: the analogue (weekly and monthly
bins) or the pace (daily and yearly bins), with the recurring projection as the
fallback when there is no variable history at all.

## Three tabs, two forecasts

The balance is **not** a third forecast: it is the income forecast minus the
expense forecast, per bin. `netForecast` takes the two results and subtracts,
including the observed part, and pairs the *bounds* instead of subtracting them
(the low pairs the income low with the expense high, because the two are
uncertain in opposite directions).

Per bin on the reference history, December 2026, month view:

| bin | expenses | income | net |
|---|---|---|---|
| 1-7 | 350 | 63 | -288 |
| 8-14 | 335 | 2 | -333 |
| 15-21 | 189 | 48 | -141 |
| 22-28 | 225 | 0 | -225 |
| 29-31 | 133 | 2,613 | **+2,480** |
| **month** | **1,234** | **2,726** | **+1,492** |

The last row is the argument for netting per bin rather than from the totals:
the salary lands in the last bin of the month, so every earlier week is negative
and the month as a whole is not. A net computed from the two totals would hide
that entirely.

The expenses and income tabs each forecast their own side, with the filter the
tab is built from; the balance card computes both and nets them. Covered by
`test/forecasting/net_forecast_test.dart`.

## Which model wins where, expenses and income

`tool/forecast_benchmark.dart --kind=income` measures the income side too (the
benchmark used to read expenses only). Per-bin / projected-total median error:

| view (bins) | model in use | expenses | income |
|---|---|---|---|
| year (monthly) | EmaForecasting | 408.6 / **2,558** | **932.8 / 11,271** |
| year (monthly) | average (pace) | **380.2** / 3,714 | 1,125.0 / 12,261 |
| month (weekly) | per-position median | **74.9 / 189** | 92.8 / 1,689 |
| month (weekly) | EmaForecasting | 141.2 / 504 | not applicable |
| week (daily) | pace | 28.9 / 73 | 0.0 / 309 |

So the analogue layer wins exactly one interval — monthly bins — where it is the
only model that improves the projected total on both sides (on expenses it gives
up the per-bin error, 408.6 against 380.2, to halve the total error). On weekly
bins it is twice as bad as the median and is not offered at all, and on daily
bins it is too noisy to try.

The model is chosen per **interval**, not per tab, so expenses and income are
served by the same layer in each view. Income is the harder side by every
measure (relative error 46.5% against 25.5% on the yearly view) because a bonus
or a 13th salary is not predictable from 12 points of history; the month view
carries a per-bin median error of 92.8 EUR but a total error of 1,689, which is
the bonus landing on one bin.

## Where the code lives

`lib/statistics/forecasting/` — pure Dart, no Flutter, so the models can be
benchmarked from the command line:

| file | responsibility |
|---|---|
| `forecast-engine.dart` | `ChartForecaster`, the orchestration |
| `forecast-fitting.dart` | fitting to the user's history: training context, model resolution, backtest |
| `forecast-compose.dart` | turning observations and estimates into bins |
| `forecast-known-amounts.dart` | the amounts that are already certain, by day |
| `forecast-bundle.dart` | what one chart receives from the engine |
| `forecast-types.dart` | the data: records, ranges, bins, settings, result |
| `forecast-bins.dart` | bin boundaries per granularity |
| `forecast-date-utils.dart` | day arithmetic on day numbers |
| `forecast-math.dart` | median, quantiles, weighted median, winsorising |
| `daily-series.dart` / `record-sets.dart` | records to a day series; direction, de-duplication, sums |
| `prediction-model.dart` | the model: analogy, positional median, or pace |
| `variable-model.dart` / `bin-observation.dart` | the contract a model implements; what a past bin looks like |
| `recurring-projection.dart` / `pace.dart` | projecting recurring movements; the robust daily rate |

The three largest files used to be one 921-line engine; the parts are split by
the question they answer ("what does the past say" versus "what should the chart
show"), and everything internal stays private to the library through `part`.

## Cost and size

One chart refresh, measured with `dart run tool/forecast_perf.dart` (510 records
of history, desktop JIT): **~3 ms**. A phone is slower, but this runs once per
chart, not per frame.

Two changes got it there, and both removed code rather than adding it:

* the rolling backtest now replays **only the model that will be used**, not
  every candidate (-20%);
* the per-layer results are computed lazily and the app never asks for them
  (-10%).

The engine is 2.3k lines including the forecast types and the date helpers,
down from 4.6k. What was deleted in total: Holt-Winters and its grid search,
Croston/TSB, the weekday profile and its shrinkage fitting, the ensemble, the
weighted blend, the model-selection race with its knobs, the MASE metric, the
per-layer accuracy report, the confidence enum, and about ten numeric helpers
that no longer had callers.

The public surface is now: `forecast()` (what the chart calls),
`forecastAll()` (the benchmark), `backtest()` (residuals for the interval) and
the settings that actually change a number.

## Limitations

* The forecast needs history: with fewer than ~15 active days the engine shows
  recorded values only.
* Only single-sign series are forecast (Expenses and Income tabs). A balance
  series mixes signs, so no forecast is produced there.
* Transfers are excluded (they are not income/expense statistics).
* The engine reads the user's default-currency values, so it needs the
  `forecastHistory` list to be loaded with the same conversion settings.

## How it looks

The estimated part of a bar is drawn on top of the recorded part, stacked, with
a **faded version of the same hue** and **45 degree stripes** over it, so an
estimate can never be mistaken for recorded spending. The stripes are painted by
a small custom bar decorator (`_ForecastHatchDecorator`) rather than by the
library's `FillPatternType.forwardHatch`, because that one fills the bar with a
hard-coded white background first and looks wrong in dark mode.

### Where the number appears

The projected **total of the period** is shown once, as a secondary line under
the recorded total in the overview card, with the same hatched swatch as the
bars: `Forecast: 1,850.00 EUR (1,600.00 - 2,100.00)`. The chart itself only
carries the estimate in its bars; an earlier version repeated the number in a
caption under the chart and it was redundant.

Each tab forecasts its own thing:

| Tab | Forecast | Model |
|-----|----------|-------|
| Expenses | spending for the rest of the period | per-interval pin (below) |
| Income | income for the rest of the period | per-interval pin |
| Balance | **net** closing balance: income estimate minus expense estimate | two forecasts combined |

The history passed to the engine must be filtered with the same predicate as the
tab's records (`forecastRecordFilter`). A mixed window makes the engine read the
series as expense-dominated, and the income tab would then forecast nothing at
all — or, worse, forecast expenses.

Design decisions, and why:

* **the projected total never replaces the recorded one.** Claus Wilke's
  *Fundamentals of Data Visualization* (chapter on uncertainty) makes the point
  that a value drawn with the same authority as a measured one is read as
  measured. So the real total stays the only large number and the projection is
  a small line, muted, like the average and median lines next to it;
* **a range, not a single figure.** The same chapter recommends intuitive
  representations over error bars for a lay audience, so the interval is spelled
  out in words and brackets instead of a ± notation;
* **progressive disclosure** (NN/g): the projection is secondary information for
  the same screen, so it is one line that can be ignored, not another card;
* **it disappears when it has nothing to say**: fully past periods, forecasts
  disabled, or a bar/pie selection active (the big number then describes the
  selection, and a period-level projection next to it would be misleading);
* **the same swatch in the card and the chart**, so the number and the striped
  bars are visibly the same thing.

## Choosing the model

Settings > Statistics > "Forecasting model" overrides the per-interval choice:

| Option | Effect |
|--------|--------|
| **Auto** (default) | the per-interval pin: average (shaped) on weekly bins, EmaForecasting on monthly bins, average on daily bins |
| Average | the shaped winsorized average everywhere |
| Median | the daily median everywhere |
| EmaForecasting | the analogue model everywhere |

Measured on the reference history, median absolute error of the projected total
(month / year / week):

| Model | Month | Year | Week |
|-------|-------|------|------|
| Auto | **212** | **3104** | **73** |
| EmaForecasting | 234 | 3104 | 109 |
| Average | 212 | 3453 | 73 |

`Auto` already uses EmaForecasting exactly where it wins (the year view) and
nowhere else, which is why forcing it globally only loses accuracy. The setting
exists because a different user may see different numbers; the benchmark can be
pointed at a backup to check (`--force=<model>`).

## Turning it off

Settings > Statistics > "Show statistics forecast"
(`PreferencesKeys.showStatisticsForecast`, default `true`) skips both the
engine call and the extra chart segment.
