# Statistics forecast

The statistics bar chart can estimate the part of the displayed period that has
not happened yet: the remaining weeks of the current month, the remaining months
of the year, the remaining days of the week. Estimates are drawn as a separate
segment on top of the recorded amount, with an 80% range.

This document explains how it works and how to measure it.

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

## Layers

`lib/statistics/forecasting/` is pure Dart: no Flutter, no `Record`, no database.
That makes it testable and runnable from a `dart run` benchmark.

| # | Layer | File | What it does |
|---|-------|------|--------------|
| 0 | Recurring projection | `variable-forecaster.dart` | Projects rent, salary and subscriptions forward from their past cadence. This part is *known*, not estimated. |
| 1 | Pace | `variable-forecaster.dart` | Robust per-day rate of variable spending: exponentially weighted, winsorized at the 95th percentile so one-offs cannot dominate. |
| 2 | Seasonal naive | `variable-forecaster.dart` | "The same bin position in the previous cycles" (e.g. the 22-28 week of the last three months), normalised per day so month length does not distort it. |
| 3 | Weekday profile | `variable-forecaster.dart` | Multiplicative Saturday/Sunday factors, shrunk towards 1 so a single busy weekend cannot triple them. |
| 4 | Holt-Winters | `ets-forecaster.dart` | Damped trend + weekly seasonality, only when there are at least 8 weeks of data. |
| 5 | Croston / TSB | `intermittent-forecaster.dart` | Methods designed for sparse, intermittent series (size of the event and interval between events). |

The final estimate is:

```
forecast(bin) = recurring(bin) + variable(bin)
```

`recurring` is deterministic. `variable` comes from a single layer (or from a
weighted blend), chosen per user by a rolling-origin backtest.

### Combination instead of selection

`ForecastMethod.weighted` blends the layers with weights proportional to
`1 / error²`, computed on the backtest. Layers worse than 1.25x the best one are
excluded so a broken model cannot drag the result. Combination is more robust
than picking a single winner on 8 noisy observations.

`ForecastMethod.ensemble` is the per-bin median of the simple layers, kept as a
separate candidate because it is more robust to a single layer going wild.

### The current bin

The bin that contains "today" is split: days up to today are *recorded*, the
remaining days are *estimated*. Models receive an explicit `ForecastWindow`
(`windowFor(i)`) so the already recorded days are never estimated twice.

## Choosing the model

`SpendingForecaster.backtest` replays the last `backtestBins` complete bins,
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
| Month | 2138 | 522 (24%) | **237** (11%) | -55% |
| Year | 26185 | 11620 (44%) | **3249** (12%) | -72% |
| Week | 492 | 129 (26%) | **89** (18%) | -31% |

Mean absolute error, for reference: month 900 -> 539 (-40%), year
15501 -> 6343 (-59%), week 297 -> 233 (-22%).

### Accuracy of a single bin

| View | Amount to forecast (mean) | Showing zero (median / P90) | Engine (median / P90) |
|------|---------------------------|-----------------------------|-----------------------|
| Month, weekly bins | 307 | 144 / 572 | **79 / 426** |
| Year, monthly bins | 2215 | 1414 / 3002 | **441 / 2083** |
| Week, daily bins | 74 | **10** / 141 | 15 / **107** |

The daily view is the interesting exception: most days are empty, so "zero" is
already a good per-day guess and the engine does not beat its median. It still
wins on the tail (P90) and on the week total, which is what the user acts on.

MASE (error relative to the seasonal-naive benchmark) is 0.73 / 0.64 / 0.66 for
the three views: the engine is 27-36% better than the standard benchmark.

Notes on that data set:

* the flat average (layers 1+3) is usually the best single layer; seasonal
  naive, Holt-Winters and Croston do not win on this user, and the blend
  correctly down-weights them;
* the remaining bias is a regime change: monthly spending went from ~1100 to
  ~4000 and back to ~1400 within six years. No model can know that in advance;
* the 80% interval contains the actual value on most complete bins, which is
  what makes the range honest rather than decorative.

## Limitations

* The forecast needs history: with fewer than ~15 active days the engine shows
  recorded values only.
* Only single-sign series are forecast (Expenses and Income tabs). A balance
  series mixes signs, so no forecast is produced there.
* Transfers are excluded (they are not income/expense statistics).
* The engine reads the user's default-currency values, so it needs the
  `forecastHistory` list to be loaded with the same conversion settings.

## Turning it off

`PreferencesKeys.showStatisticsForecast` (default `true`) disables both the
engine call and the extra chart segment.
