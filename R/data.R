#' npmatch evaluation frame (1,502-org benchmark)
#'
#' The candidate-level evaluation frame for the hand-labeled 1,502-organization
#' benchmark: one row per (source organization x BMF candidate), joined with the
#' ground-truth labels. Group rows by `uei` to see a source org's competing
#' candidates; `is_top_candidate == 1` marks the algorithm's chosen pick and
#' `is_gt_ein == 1` marks the row whose EIN is the ground-truth correct match.
#'
#' Alongside similarity features it carries the full review evidence: normalized
#' name variants, IDF-annotated tokens, geographic-agreement flags, the veto
#' trail, imported BMF context (`BMF_*`) and SAM context (`SAM_*`), and the
#' ground-truth columns (`gt_*`). Every column is described in
#' `vignette("training-dataset", package = "npmatch")` and the field-level
#' `vignette("candidate-evaluation-frame", package = "npmatch")`.
#'
#' It covers the development tranche of [npmatch_groundtruth] only
#' (`tranche == "dev_2026_08"`). Its `gt_*` columns and `is_gt_ein` carry the
#' labels as corrected in December 2026; the candidates and their features are
#' unchanged from the frame's original build.
#'
#' @format A data frame with 2,763 rows and 150 columns.
#' @source SAM / USASpending nonprofit registrations matched to the IRS Business
#'   Master File (unified active + inactive, 2026-01 vintage). See
#'   `vignette("training-dataset", package = "npmatch")`.
#' @seealso [npmatch_groundtruth]
"npmatch_eval"

#' npmatch ground-truth labels (development benchmark + holdout)
#'
#' Query-level ground-truth labels: one row per source organization. This is
#' the archival label key, the training/validation target that the evaluation
#' frame joins onto. It holds two tranches, told apart by `tranche`:
#'
#' * `"dev_2026_08"` (1,502 rows): the development benchmark, 1,000 random and
#'   502 oversampled hard cases, labeled in August 2026 and corrected in
#'   December 2026 (`gt_method == "relabel_2026_12"`). The cascade's rules were
#'   tuned against these labels, and [npmatch_eval] covers exactly these rows.
#' * `"holdout_2026_12"` (1,000 rows): fresh SAM registrations labeled blind in
#'   December 2026 to validate the cascade after it was frozen. The labelers
#'   never saw the cascade's picks. Drawn at random from the May 2026 SAM
#'   nonprofit extract after removing earlier-labeled entities, foreign
#'   addresses and for-profit legal names (LLC, LP and similar).
#'
#' Report performance on the tranches separately. Once any rule is tuned with
#' the holdout's errors in view (the widened `affiliate_suffix` rule was), the
#' holdout is no longer a clean out-of-sample test of that rule; a further
#' validation needs a new fresh sample.
#'
#' @format A data frame with 2,502 rows and 18 columns:
#' \describe{
#'   \item{uei}{Source (SAM) Unique Entity ID.}
#'   \item{tranche}{`"dev_2026_08"` or `"holdout_2026_12"`; see above.}
#'   \item{sample_type}{`"random"` (1,000 representative) or `"hard"` (502
#'     oversampled) in the dev tranche; `"random_screened"` in the holdout.}
#'   \item{sam_name}{Source organization legal name.}
#'   \item{gt_is_match}{`TRUE` if a correct BMF EIN exists.}
#'   \item{gt_outcome_class}{`in_bmf_match` / `nonprofit_not_in_bmf` /
#'     `not_a_nonprofit` / `no_match_or_na` / `cant_determine`.}
#'   \item{gt_ein}{The correct EIN (may be an inactive-BMF or externally-collected EIN).}
#'   \item{gt_ein_in_bmf, gt_ein_bmf_active}{Whether `gt_ein` is in the BMF, and
#'     active; `gt_ein_bmf_active` is `NA` where the EIN is not in the BMF.}
#'   \item{gt_method, gt_confidence, gt_notes}{How the label was determined,
#'     confidence, and notes. `gt_method` is `"blind_label"` throughout the
#'     holdout, whose `gt_notes` carry the labeler's evidence.}
#'   \item{gt_method_detail}{Finer sub-tag on `gt_method` - for example
#'     `match:cross_state?`, `nonprofit_not_in_bmf:inactive`,
#'     `not_a_nonprofit:for_profit` or `screen:name`. In the holdout:
#'     `double_labeled` (labeled independently twice and agreed),
#'     `double_labeled:settled`, `adjudicated:kept` or `adjudicated:changed`
#'     (reviewed because label and cascade disagreed). Empty string where no
#'     sub-tag applies, which is most rows.}
#'   \item{screen_active}{Whether the EIN found by the tier-1 BMF screen was
#'     active in the BMF. `NA` wherever that screen produced no EIN, which is
#'     always the case for `gt_method == "algo_auto"` and for the holdout.}
#'   \item{algo_tier_at_label}{The tier the matching algorithm assigned at the
#'     time the label was made: `"YES"`, `"MAYBE"`, `"NO"`, or `"ZERO_CAND"`
#'     when blocking surfaced no candidate at all. A frozen snapshot, so it
#'     does not move when the algorithm changes. For the holdout it is the
#'     frozen cascade (commit `ffa67cf`) run against the NCCS unified BMF.}
#'   \item{algo_pick_ein_at_label}{The EIN the algorithm picked at that same
#'     moment, hyphenated as in `gt_ein`; empty string for exactly the
#'     `"ZERO_CAND"` rows. Compare against `gt_ein` to see where the
#'     algorithm was right.}
#'   \item{labeled_by}{Provenance of the label.}
#'   \item{label_date}{Date the label was assigned, as a character string.}
#' }
#' @source Built by `dev/build-groundtruth.R`. See
#'   `vignette("training-dataset", package = "npmatch")`.
#' @seealso [npmatch_eval]
"npmatch_groundtruth"
