<div id="main" class="col-md-9" role="main">

# npmatch ground-truth labels (development benchmark + holdout)

<div class="ref-description section level2">

Query-level ground-truth labels: one row per source organization. This
is the archival label key, the training/validation target that the
evaluation frame joins onto. It holds two tranches, told apart by
`tranche`:

</div>

<div class="section level2">

## Usage

<div class="sourceCode">

``` r
npmatch_groundtruth
```

</div>

</div>

<div class="section level2">

## Format

A data frame with 2,502 rows and 18 columns:

-   uei:

    Source (SAM) Unique Entity ID.

-   tranche:

    `"dev_2026_08"` or `"holdout_2026_12"`; see above.

-   sample_type:

    `"random"` (1,000 representative) or `"hard"` (502 oversampled) in
    the dev tranche; `"random_screened"` in the holdout.

-   sam_name:

    Source organization legal name.

-   gt_is_match:

    `TRUE` if a correct BMF EIN exists.

-   gt_outcome_class:

    `in_bmf_match` / `nonprofit_not_in_bmf` / `not_a_nonprofit` /
    `no_match_or_na` / `cant_determine`.

-   gt_ein:

    The correct EIN (may be an inactive-BMF or externally-collected
    EIN).

-   gt_ein_in_bmf, gt_ein_bmf_active:

    Whether `gt_ein` is in the BMF, and active; `gt_ein_bmf_active` is
    `NA` where the EIN is not in the BMF.

-   gt_method, gt_confidence, gt_notes:

    How the label was determined, confidence, and notes. `gt_method` is
    `"blind_label"` throughout the holdout, whose `gt_notes` carry the
    labeler's evidence.

-   gt_method_detail:

    Finer sub-tag on `gt_method` - for example `match:cross_state?`,
    `nonprofit_not_in_bmf:inactive`, `not_a_nonprofit:for_profit` or
    `screen:name`. In the holdout: `double_labeled` (labeled
    independently twice and agreed), `double_labeled:settled`,
    `adjudicated:kept` or `adjudicated:changed` (reviewed because label
    and cascade disagreed). Empty string where no sub-tag applies, which
    is most rows.

-   screen_active:

    Whether the EIN found by the tier-1 BMF screen was active in the
    BMF. `NA` wherever that screen produced no EIN, which is always the
    case for `gt_method == "algo_auto"` and for the holdout.

-   algo_tier_at_label:

    The tier the matching algorithm assigned at the time the label was
    made: `"YES"`, `"MAYBE"`, `"NO"`, or `"ZERO_CAND"` when blocking
    surfaced no candidate at all. A frozen snapshot, so it does not move
    when the algorithm changes. For the holdout it is the frozen cascade
    (commit `ffa67cf`) run against the NCCS unified BMF.

-   algo_pick_ein_at_label:

    The EIN the algorithm picked at that same moment, hyphenated as in
    `gt_ein`; empty string for exactly the `"ZERO_CAND"` rows. Compare
    against `gt_ein` to see where the algorithm was right.

-   labeled_by:

    Provenance of the label.

-   label_date:

    Date the label was assigned, as a character string.

</div>

<div class="section level2">

## Source

Built by `dev/build-groundtruth.R`. See
`vignette("training-dataset", package = "npmatch")`.

</div>

<div class="section level2">

## Details

-   `"dev_2026_08"` (1,502 rows): the development benchmark, 1,000
    random and 502 oversampled hard cases, labeled in August 2026 and
    corrected in December 2026 (`gt_method == "relabel_2026_12"`). The
    cascade's rules were tuned against these labels, and
    [npmatch_eval](https://nonprofit-open-data-collective.github.io/npmatch/reference/npmatch_eval.md)
    covers exactly these rows.

-   `"holdout_2026_12"` (1,000 rows): fresh SAM registrations labeled
    blind in December 2026 to validate the cascade after it was frozen.
    The labelers never saw the cascade's picks. Drawn at random from the
    May 2026 SAM nonprofit extract after removing earlier-labeled
    entities, foreign addresses and for-profit legal names (LLC, LP and
    similar).

Report performance on the tranches separately. Once any rule is tuned
with the holdout's errors in view (the widened `affiliate_suffix` rule
was), the holdout is no longer a clean out-of-sample test of that rule;
a further validation needs a new fresh sample.

</div>

<div class="section level2">

## See also

<div class="dont-index">

[npmatch_eval](https://nonprofit-open-data-collective.github.io/npmatch/reference/npmatch_eval.md)

</div>

</div>

</div>
