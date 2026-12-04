# Forecasting a budget

A budget answers "how much of this limit have I used". The forecast answers the
next question: **where does this cycle end**. It is deliberately not the
statistics forecaster.

## Why not the statistics model

The statistics forecaster is calendar-shaped: its bins are the weeks of a month
(1-7, 8-14, ...) and the months of a year, because a chart is a calendar. A budget
is not:

* its cycle can start on any day (`15 Oct - 14 Nov`) and can last a day, four
  weeks, three months or any custom interval;
* it can filter any mix of categories, tags and wallets, count one side of a
  transfer and net income against expenses (`BudgetType.saving`).

Reusing the calendar bins would count records outside the cycle and spread the
estimate over days the budget does not cover. More importantly, all the budget
semantics already exist in `matchingBudgetRecords` and `budgetProgressAmount`;
re-deriving a series for the forecaster would duplicate them and drift.

## The model: a burn-down

```
projected = spent so far + what is typically left at this point of the cycle
```

"What is typically left" is the median of `cycle total - amount at the same
elapsed day` over the previous cycles of the same budget, computed with the same
filters. The median — not the mean — because one holiday month should not decide
the next six.

This is the linear idea done honestly. A straight line (`spent / elapsed x total`)
is wrong exactly for the budgets that need the forecast most: a budget filtered on
rent spends everything on the first day, and a line would multiply it by thirty.

## How it adapts

Two dimensions, and they behave differently.

**As the cycle advances**, the cut point in the previous cycles advances with it:
at day 10 the model asks "how much was still missing on the 10th?", at day 25 "on
the 25th?". Near the end there is almost nothing left to project, so the number
converges on what has actually been spent — which is the only honest thing to say
on the last day. A cycle whose last day is today has no projection at all.

**As records arrive**, the recorded part grows immediately. What does *not* change
on its own is the remainder: the median of previous cycles is blind to this cycle
running at twice the usual pace. So the remainder is scaled by the deviation of
the current cycle from its usual pace at the same point of the cycle, weighted by
`levelWeight` and clamped to `[0.5, 2]`:

```
scale = 1 + levelWeight * (spent so far / typical at this point - 1)
```

`levelWeight` is 0.3, which the measurement chose: on the reference history it
improves the mean absolute error of "all expenses" from 936 to 891 on day 5 and
from 837 to 812 on day 10, and leaves a small category untouched. Half the weight
is already too much at the end of the cycle, where the remaining evidence is thin.

Two consequences worth knowing:

* the pace is measured on what is recorded **up to today**, not on the whole
  cycle: a rent the user already dated for the 28th is inside the recorded amount
  and would otherwise make this cycle look twice as fast as usual;
* what is already scheduled is subtracted from the typical remainder before it is
  scaled. A rent dated the 28th is counted once, as a record — not once as a
  record and once as typical late spending.

Saving budgets get no pace scaling: their running total is a difference that can
sit near zero, and a ratio against it would explode. Their timing noise cannot be
repaired by scaling a remainder.

Two guards:

* a cycle that has barely begun (fewer than three days) with no history says
  nothing rather than guessing;
* a budget with fewer than two cycles behind it falls back to the straight line,
  which is all that can be said about a brand-new budget.

A saving budget is a net: income adds and expenses subtract, and an expense still
to come makes the remainder legitimately negative, so the projection may end
below what has been recorded so far.

## Measured

Median absolute error of the projected **cycle total**, on the reference history
(six years), at five points of the cycle:

| budget | day | burn-down | straight line |
|---|---|---|---|
| all expenses, monthly | 5 | **440** | 928 |
| | 10 | **387** | 565 |
| | 15 | **260** | 562 |
| | 20 | **177** | 297 |
| | 25 | **76** | 170 |
| one category, monthly | 5 | **56** | 108 |
| | 10 | **47** | 71 |
| | 15 | **32** | 47 |
| | 20 | **28** | 37 |
| | 25 | 26 | **22** |
| saving budget (net), monthly | 5 | **1140** | 4237 |
| | 10 | **763** | 3417 |
| | 15 | **838** | 3272 |
| | 20 | **711** | 3078 |
| | 25 | **547** | 2562 |

The burn-down wins by 2-6x almost everywhere; the straight line only edges ahead
at the very end of a small category, where the two are within noise. The same
comparison on mean absolute error keeps the ranking but the numbers double: a
couple of anomalous months (October and November 2025, above 20,000 EUR) drag any
mean, which is why the table reports medians.

Saving budgets stay noisy (an error of ~800 EUR on a net of ~1500): their total
depends on *when* income and expenses land, which a remainder cannot repair. If
that proves confusing in the interface, the honest move is to show the projection
for expense budgets only.

## Against the statistics forecast that was already there

The budget detail page opens the statistics page filtered to the budget, and that
page draws its own forecast. Measured on the same task — the median absolute error
of the cycle total, calendar-aligned monthly budget, 48 months:

| day | burn-down | statistics, a year of history | statistics, as the budget page ran it |
|---|---|---|---|
| 5 | 443 | **388** | 1146 |
| 10 | 429 | **409** | 524 |
| 15 | **271** | 341 | 409 |
| 20 | **189** | 207 | 212 |
| 25 | **73** | 91 | 125 |

Three readings:

1. **As it ran**, the statistics forecast was the worst of the three: the budget
   page never passed `forecastHistory`, so the model fitted itself on the visible
   month alone. Fixed by passing a year of the same budget before the range
   (1146 -> 388 on day 5).
2. **Fixed**, it is slightly better early in the cycle and worse from the middle
   onwards. The two are within 15% of each other, so accuracy alone does not pick
   a winner.
3. **Structure does.** The statistics forecaster is correct only for cycles that
   line up with the calendar; the burn-down is correct for a cycle that starts on
   any day, and it honours the budget's own rules (transfer sides, saving budgets
   netted, wallet currencies).

Hence the recommendation: the budget screen answers "where does this cycle end"
with the burn-down, and the statistics page keeps its own forecast for what it is
good at — the shape of the period, week by week.

## The code

| file | what it holds |
|---|---|
| `lib/budgets/budget-forecast.dart` | the model: `projectBudget` and `BudgetProjection` |
| `lib/budgets/budget-bar-layout.dart` | where the counts go: pure functions, no widgets |
| `lib/budgets/budget-forecast-widgets.dart` | `BudgetProgressBar` and its painter |

Three decisions worth keeping:

**The bar does not depend on the forecast.** `BudgetProgressBar` takes the spent
amount, the target and an *optional* forecast. A budget with no history and nothing
spent has nothing to project — it still shows its fill, its ticks and its two
counts. An early version drew the bar only when a projection existed, and a new
budget lost its numbers.

**One index, not a dozen scans.** The budget's rules compared per record — category
names, tags, wallet ids, the preferences lookup — cost more than everything else:
asking them once per past cycle took 1.09 s for ten budgets over the reference
history. They are now applied once, the amounts are summed per day, and every past
cycle is two binary searches: **19 ms per budget** over 3000 records.

**The date rule has one home.** `_isInBudgetCycle` decides which day a record falls
on for `matchingBudgetRecords`, so slicing a history by date elsewhere cannot
disagree with it.

## In the interface

The **budget card** and the **detail header** show:

```
                    Forecast: 1.500 €
[██████████¦░░░░░░¦]
1.100 €      1.200 €
```

A tick for every value, a count for every tick:

| mark | means |
|---|---|
| the solid fill | what has been spent |
| the striped stretch after it | what is still to come, from today to the projection |
| the solid tick in the budget's colour | where today stands |
| the grey tick | where the budget is |
| the dashed tick | where the cycle is heading |
| the count above | what the cycle is heading to, red past the budget |
| the counts below | today and the budget |

The projection's count sits above the bar, the other two below: what will be, over
what is. The stripes cover exactly the part that is estimated — the first version
striped the spent part, which read as an estimate of something that had already
happened — with the geometry the charts use, so the pattern means one thing across
the app.

Each count is centred on its own mark, so a figure and a mark cannot be read as
two unrelated things. Where two counts would touch, the row is swept left to right
and then back from the right edge: a first version clamped each figure to the bar
instead, which — when today and the budget were close together near the end — put
one on top of the other and left nothing readable. The counts are measured with the style `Text` actually
resolves — merged with the ambient one and with the text scale — or the measured
width is short by the letter spacing and they are placed for a size they do not
have. Where they would touch, they are pushed apart left to
right; where they cannot all fit, the budget's count goes first (the tick already
shows it), then today's, and the forecast stays. Staying inside the bar wins over
keeping the gap: a count pressed against its neighbour is still readable, one cut
by the edge is not.

The card's old `1.100 € / 1.200 €` line and the detail header's `/ 1.200 €` are
gone: the bar carries those numbers now, in the place they belong.

The scale runs to whichever of the three is largest, so nothing is drawn outside
the bar. Scaling to the budget alone put the marker on the last pixel when the
projection overshot it, where the rounded clip cut it in half and it disappeared —
and that is the case worth seeing.

A striped area was the first version and read wrongly: the bar looked already spent
up to the projection. The fill now means what happened and the marker means what
will, which is the same distinction the charts make with their stripes — carried
here by the swatch of the line underneath.

Past the budget, the stretch still to come is tinted red, and anything actually
spent past the budget is solid error colour.

The line says `Forecast`, the word already translated for the statistics. No new
strings: the warning is the colour.

The forecast appears **only for the current cycle** — a past cycle is a fact, a
future one has no elapsed days to extrapolate from.

The forecast is also **removed from the statistics page opened from a budget**
(`showForecast: false`). Two forecasts for the same cycle disagreed, and the
calendar one is the weaker of the two: it is only correct for cycles that line up
with the calendar, and it cannot see the budget's own rules.

## Where it plugs in

`lib/budgets/budget-forecast.dart` — pure Dart, no Flutter, no widgets:

```dart
final projection = projectBudget(
  budget: budget,
  records: allRecords,          // the profile's records, unfiltered
  now: DateTime.now(),
  walletCurrencyMap: walletCurrencyMap,
);
// projection.spent, .projected, .remainingToTarget, .allowancePerDay
```

Returns null when there is nothing honest to say: the cycle is over, has not
started, or has too little behind it. The caller decides the wording.
