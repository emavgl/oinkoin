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
| all expenses, monthly | 5 | **429** | 928 |
| | 10 | **351** | 565 |
| | 15 | **261** | 562 |
| | 20 | **157** | 297 |
| | 25 | **68** | 170 |
| one category, monthly | 5 | **56** | 108 |
| | 10 | **46** | 71 |
| | 15 | **39** | 47 |
| | 20 | **30** | 37 |
| | 25 | 24 | **22** |
| saving budget (net), monthly | 5 | **1140** | 4237 |
| | 10 | **763** | 3417 |
| | 15 | **838** | 3272 |
| | 20 | **711** | 3078 |
| | 25 | **547** | 2562 |

The burn-down wins by 2-6x almost everywhere; the straight line only edges ahead
at the very end of a small category, where the two are within noise.

Saving budgets stay noisy (an error of ~800 EUR on a net of ~1500): their total
depends on *when* income and expenses land, which a remainder cannot repair. If
that proves confusing in the interface, the honest move is to show the projection
for expense budgets only.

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
