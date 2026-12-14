<div id="main" class="col-md-9" role="main">

# Select best matches per query record

<div class="ref-description section level2">

Reduces scored, vetoed candidate pairs to the best reference entity per
query record, and — because the useful MAYBE/NO review set is wider than
a single best guess — also surfaces the best match under two *loosened*
views:

</div>

<div class="section level2">

## Usage

<div class="sourceCode">

``` r
np_select(pairs, config = np_config(), include_vetoed = FALSE)
```

</div>

</div>

<div class="section level2">

## Arguments

-   pairs:

    Scored + vetoed `np_pairs` (see `np_score()`, `np_veto()`).

-   config:

    An `np_config` (see `np_config()`). Used here: the tie-handling
    settings (`tie_band`, `tie_high`, `tiebreak`), which decide when the
    `overall` pick counts as a tie and how it is broken;
    `prefer_primary`; and the MAYBE threshold, which a swapped-to record
    must reach.

-   include_vetoed:

    If `TRUE`, vetoed pairs remain eligible (recorded, not dropped).
    Default `FALSE`.

</div>

<div class="section level2">

## Value

A one-row-per-query data frame of class `np_selection` with the chosen
`overall_*` match and the alternative `name_*` / `addr_*` matches.

</div>

<div class="section level2">

## Details

-   `overall` best by combined `score` (the primary decision),

-   `name` best by name similarity alone (address ignored beyond
    blocking),

-   `addr` best by address similarity alone (name ignored).

When the three views disagree, that disagreement is itself signal for
review. Vetoed pairs are excluded from every "best" pick by default.

</div>

<div class="section level2">

## Preferring a current legal name

A reference can hold several records per EIN: the legal name, DBAs, and
(from matchdb) names observed in other sources, some of them for
inactive EINs. When the `overall` pick matched through a *secondary*
record (a DBA or observed name, or an inactive EIN) and a *different*
EIN matches through its active legal name at least as well on name
similarity, scoring at least the MAYBE threshold, the pick moves to that
EIN. The swap is recorded in `overall_primary_swap`, and `np_tier()`
holds a swapped pick at MAYBE: the evidence pointed two ways, so a
reviewer confirms it. Turn this off with `prefer_primary = FALSE` in
`np_config()`.

The runner-up behind `overall_margin` is the best score of a *different*
EIN, so two records of the same EIN never count as a near-tie.

</div>

</div>
