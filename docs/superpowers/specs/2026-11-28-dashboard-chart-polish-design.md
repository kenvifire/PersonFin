# Dashboard Chart Polish — Design

## Intent

After the Nov 15 UI redesign shipped, we looked at two mature open-source
finance trackers (finanze, moneymatter) for UI ideas. Four of their patterns
are worth adapting to PersonFin's dashboard: a gradient-filled trend line, a
tap-for-breakdown tooltip, stat tiles summarizing the active grouping, and a
toggleable chart legend. This doc scopes those four into a buildable change.

## Goals

- Make the net worth trend chart read as a polished dashboard, not a bare
  line plot: a subtle fill under the Total line, and a tap tooltip that
  shows the date and each series' value (today, no date is visible
  anywhere on the chart).
- Let the account/asset-class/currency breakdown be read at a glance via
  stat tiles, instead of only the account list further down the screen.
- Let someone with many accounts declutter a crowded multi-line chart by
  hiding series from the legend.

## Non-goals

- No new chart library — `fl_chart` only, per the existing project
  constraint.
- No new backend endpoints or schema fields. Everything renders from data
  the dashboard already fetches (`GET /dashboard` and `GET /dashboard/trend`).
- No persistence of toggle/filter state across navigation or reload.
- No changes to the snapshot-based data model, or to `AccountBreakdownList`'s
  existing country/asset-class text summary — it stays as-is; the new tiles
  are additive, not a replacement (see Approaches).

## Anti-goals

- A tooltip or tile that breaks (crashes, shows "NaN", or divides by zero)
  when a series has exactly one data point (an account with a single
  snapshot ever taken).
- Legend-toggle state leaking across an unrelated group-by tab (e.g. hiding
  "equity" in the Asset Class tab silently also hiding an unrelated
  "equity"-named account if the user switches to the Account tab).

## Constraints

- `fl_chart` only; no new packages.
- No backend changes.
- Must keep `flutter analyze` clean and all existing frontend/backend tests
  green.
- New colors/styling pull from `theme.dart`'s existing palette constants
  (`kColorAccent`, `kColorPositive`, etc.) — no new hardcoded colors.

## Approaches

There is one sensible way to build this: extend the existing
`GroupedTrendChart` widget in place (fl_chart's own `touchTooltipData` and
`BarAreaData` APIs cover the tooltip and gradient directly) and add one new
small widget for the stat tiles, sourced from data the screen already holds.

Two alternatives were considered and don't fit:
- **A richer charting library** for nicer built-in tooltips/gradients —
  rejected outright by the project's own "fl_chart only" constraint from the
  Nov 15 plan, and unnecessary: fl_chart's `LineTouchData` and
  `BarAreaData` already do exactly what's needed.
- **A backend-computed "current breakdown per group-by mode" endpoint** —
  would let the tiles use server-aggregated totals instead of the last
  point of each already-fetched trend series. Rejected: it's a new backend
  surface for data that's already available client-side (the last point of
  each `TrendSeries` *is* that key's current value, by construction), and
  this batch is scoped to be backend-free.

## Decided design

**1. Gradient fill — Total tab only.** Apply a `BarAreaData` gradient fill
(series color at ~20% opacity fading to transparent) only when the chart is
rendering a single series (`series.length == 1`, i.e. the "Total" tab).
Multi-series views (Account/Asset Class/Currency) keep bare lines — stacking
several translucent fills would muddy exactly the comparison those views
exist for.

**2. Tap tooltip.** Enable `lineTouchData` with a `touchTooltipData` showing,
for the touched date: the formatted date, each visible series' key and
value, and (when 2+ series are visible) a summed Total row. Add a vertical
touch-indicator line. This is also the only place a date will appear on the
chart — titles stay off per the existing design.

**3. Stat tiles — track the active group-by tab.** A new widget renders one
tile per series currently shown in the chart (same list `_visibleSeries`
already computes), each tile showing the series' key, its last point's value
(the series' current value), and a color dot matching `colorForKey` — so a
tile's color always matches its line/legend color. Tiles sort descending by
value. On the **Total** tab there's only one series (redundant with the
hero number above), so tiles are hidden entirely there — the existing
`AccountBreakdownList` text summary (byAssetClass/byCountry) still gives
Total-tab context, unchanged. Placement: directly below the chart, above
the account-filter chips / drift banner.

**4. Toggleable legend.** `GroupedTrendChart` becomes a `StatefulWidget`
holding a local `Set<String> hiddenKeys`. Tapping a legend row toggles its
key; hidden series are dropped from the chart's lines (and thus from
gradient-fill/tooltip eligibility) but stay in the legend, dimmed, so they
can be re-enabled. `dashboard_screen.dart` passes
`key: ValueKey(provider.groupBy)` when constructing the chart, so switching
group-by tabs always starts with a fresh (all-visible) toggle state instead
of carrying stale hidden keys across unrelated key-spaces (anti-goal above).
Toggling a series in the legend does **not** affect the stat tiles — tiles
stay a complete, objective summary regardless of what's hidden in the chart.

## What's left to the builder

- Exact new widget/file name for the stat tiles (e.g.
  `group_summary_tiles.dart`).
- Exact tooltip box styling (padding, border radius) within theme tokens.
- Exact tile wrap spacing/sizing — match the existing legend's `Wrap`
  spacing (16/8) unless there's a reason to diverge.
