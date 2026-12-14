#' npmatch canonical fields
#'
#' The internal, dataset-agnostic column names every npmatch stage works with.
#' Query and reference frames are mapped onto these by [np_query()] /
#' [np_reference()]. Not every field will be populated for every dataset; the
#' geography-adaptive machinery keys off which of the geo fields are present.
#'
#' @format A character vector of canonical field names.
#' @export
np_fields <- c(
  ".id", ".ein",
  "name", "dba", "division",
  "street", "unit", "city", "county", "state", "zip5", "zip_plus4",
  "active"      # reference-only: TRUE if the EIN is in the active BMF (else in the
                # unified/inactive file). NA when the reference is not flagged.
)

#' Geographic profiles
#'
#' npmatch adapts blocking, comparison, and weighting to the geographic detail
#' available in the *query* dataset. A profile is an ordered set of geo fields;
#' `np_geo_profiles()` lists the ones npmatch recognises, weakest to strongest.
#' State is the minimum (and the default blocking key); richer profiles add
#' comparison fields and shift weight away from the name.
#'
#' @return A named list; each element is the character vector of geo fields that
#'   defines that profile.
#' @export
np_geo_profiles <- function() {
  list(
    state             = c("state"),
    city_state        = c("city", "state"),
    county_state      = c("county", "state"),
    zip_city_state    = c("zip5", "city", "state"),
    street_full       = c("street", "city", "state", "zip5"),
    street_unit_full  = c("street", "unit", "city", "state", "zip5")
  )
}

#' Configuration for a linkage run
#'
#' Bundles the comparators, per-field weights, tier thresholds, and active veto
#' rule set so a run is reproducible and tunable. Weights are supplied per geo
#' profile; [np_detect_geo()] picks the profile at run time and [np_score()]
#' uses the matching weight vector. Weights need not sum to 1 — they are
#' normalised internally.
#'
#' @param weights Named list mapping geo-profile name to a named numeric vector
#'   of field weights. Fields absent from a profile are ignored.
#' @param thresholds Named numeric of length 2, `yes` and `maybe`, on the
#'   0-1 score scale. `score >= yes` -> YES; `>= maybe` -> MAYBE; else NO.
#' @param min_margin Minimum lead the best match must have over the runner-up
#'   (next-best distinct entity) to be auto-accepted. A near-tie (`margin <
#'   min_margin`) is held at MAYBE for disambiguation even above `yes`.
#' @param tie_band Score window below the top candidate within which other
#'   candidates count as "tied" (used to flag 2-3 close candidates).
#' @param tie_high When tied candidates are all at or above this score, the tie
#'   is broken by the `tiebreak` rule instead of the combined score.
#' @param tiebreak How to break a high tie: `"name"` picks the tied candidate
#'   with the highest name similarity (address is uninformative when several
#'   strong candidates exist); `"none"` keeps the combined-score pick.
#' @param distinct_name_maxfreq,distinct_name_floor Distinctive-name promotion
#'   (hier scoring): an exact name match on a name shared by at most
#'   `distinct_name_maxfreq` reference records is trusted even without address
#'   corroboration, its score floored up to `distinct_name_floor`.
#' @param distinct_name_min_idf Minimum summed token IDF the reference name must
#'   carry to be eligible for the distinctive-name promotion. Defaults to `0`,
#'   i.e. **disabled**: it was added on the theory that `distinct_name_maxfreq`
#'   measures lexical rarity rather than identifying power, but measured on
#'   990-PF grants it moved only 2 matches, net zero. The theory was right and
#'   the target was wrong -- the reference legal names behind the generic-name
#'   errors are not generic at all (`FORT JONES COMMUNITY CHURCH`,
#'   `CHRIST CHURCH OF BEAVER SPRINGS`); the matches had been made on those
#'   records' short generic DBAs. `distinct_name_main_only` is the fix that
#'   works. Retained because the mechanism is sound and may suit another
#'   reference; has no effect unless `token_idf` was supplied to [np_compare()].
#' @param distinct_name_main_only Restrict the distinctive-name promotion to
#'   matches made on the reference's PRIMARY name. `name_freq` and
#'   `name_idf` describe that primary name, but [np_compare()] keeps the best of
#'   the name/DBA/division cross-product, so a match made on a DBA is justified
#'   by statistics about a different string. A DBA is often a short generic trade
#'   name whose rarity means nothing. Has no effect unless the pairs carry
#'   `name_ver_y`.
#' @param distinct_name_floor_xstate Lower promotion floor applied when the
#'   distinctive-name match is *not* state-confirmed (query and candidate in
#'   different states, or no state to compare). Cross-state exact-name-only
#'   matches are far less reliable than same-state ones, so they are floored to
#'   this lower value (landing in MAYBE for review) rather than `distinct_name_floor`.
#' @param overlap_maybe_floor Minimum token-overlap name score for a
#'   containment/acronym recovery match to be floored to the MAYBE tier. Such
#'   matches (found only via token overlap, not JW/DBA) are always capped below
#'   YES -- containment cannot separate a parent from a subsidiary or chapter --
#'   so they surface for review rather than auto-accepting.
#' @param name_comparator,addr_comparator reclin2 comparator constructors used
#'   for name-like and address-like fields respectively.
#' @param jw_threshold Jaro-Winkler floor passed to the comparators; per-field
#'   similarities below this are set to 0 (reduces noise from unrelated pairs).
#' @param jw_p Winkler prefix-boost factor `p`. `NULL` (the default) preserves
#'   the behaviour npmatch has always had, which is **not** uniform: the
#'   name/geo comparison runs through `reclin2::cmp_jarowinkler()`, which calls
#'   `stringdist(method = "jw")` with no `p` and so computes plain **Jaro**
#'   (`p = 0`), while the name/DBA cross-products in [np_compare()] use
#'   `p = 0.1`, i.e. real Jaro-Winkler. Two metrics for one quantity, with the
#'   same `jw_threshold` floor applied to both. Setting `jw_p` to a number uses
#'   it for *both* paths, which is what makes the two comparable. Standard
#'   Jaro-Winkler uses 0.1 and requires `p <= 0.25`.
#' @param substring_p Minimum sliding-window partial ratio for substring credit,
#'   or `NULL` (the default) to disable it, which is a no-op. When set, pairs
#'   whose name/DBA similarity did not clear `jw_threshold` but whose address is
#'   confirmed get a substring score (see `.np_partial_ratio()`), and a match
#'   found only that way is marked `name_match_type = "substring"` and capped
#'   below YES by [np_score()] exactly as token overlap is -- a substring cannot
#'   separate a parent from a chapter. 0.85-0.90 is a sensible starting range.
#' @param rules A veto rule set as returned by [np_default_rules()] (or a
#'   user-extended version).
#' @param geo_weights Named numeric of location-granularity credits used by
#'   `np_score(method = "hier")` (see [np_default_geo_weights()]).
#' @param prefer_primary When the overall pick matched through a secondary
#'   record -- a DBA or observed (alias) name, or an inactive EIN -- and another
#'   candidate EIN's active legal name matches at least as well by name and
#'   scores at least `thresholds["maybe"]`, pick that EIN instead and hold the
#'   query at MAYBE (`overall_primary_swap`). An alias should not outrank an
#'   organisation's own current name; the two are a name tie a reviewer settles.
#'   Default `TRUE`.
#' @param corroborate_name_below A YES whose name similarity is below this
#'   value is held at MAYBE unless the house number also agrees
#'   (`geo_stnum == 1`). Token-overlap matches below 0.90 were the source of
#'   most wrong auto-accepts (dev/TOKEN-STATE-PRECISION.md). `NULL` disables.
#' @param hold_inactive_inexact Hold a YES at MAYBE when the picked EIN is
#'   inactive (`bmf_active = FALSE` on every matched row) and none of its legal
#'   names equals the query name (`overall_inactive_inexact`). A reference with
#'   no active flag is unaffected. Default `TRUE`.
#' @param name_geo Named numeric `c(name=, geo=)` splitting the hierarchical
#'   score between the name and the geo sub-score. Should sum to 1.
#' @return An object of class `np_config`.
#' @export
np_config <- function(weights    = np_default_weights(),
                      thresholds = c(yes = 0.78, maybe = 0.65),
                      min_margin = 0.05,
                      tie_band = 0.05, tie_high = 0.95, tiebreak = "name",
                      distinct_name_maxfreq = 3, distinct_name_min_idf = 0,
                      distinct_name_main_only = TRUE,
                      distinct_name_floor = 0.90,
                      distinct_name_floor_xstate = 0.72,
                      overlap_maybe_floor = 0.80,
                      name_comparator = "jaro_winkler",
                      addr_comparator = "jaro_winkler",
                      jw_threshold = 0.85,
                      jw_p = NULL,
                      substring_p = NULL,
                      rules = np_default_rules(),
                      geo_weights = np_default_geo_weights(),
                      name_geo = c(name = 0.6, geo = 0.4),
                      prefer_primary = TRUE,
                      corroborate_name_below = 0.90,
                      hold_inactive_inexact = TRUE) {
  stopifnot(all(c("yes", "maybe") %in% names(thresholds)))
  if (!is.null(jw_p)) {
    stopifnot(is.numeric(jw_p), length(jw_p) == 1L, jw_p >= 0, jw_p <= 0.25)
  }
  if (!is.null(substring_p)) {
    stopifnot(is.numeric(substring_p), length(substring_p) == 1L,
              substring_p > 0, substring_p <= 1)
  }
  structure(
    list(
      weights         = weights,
      thresholds      = thresholds,
      min_margin      = min_margin,
      tie_band        = tie_band,
      tie_high        = tie_high,
      tiebreak        = tiebreak,
      distinct_name_maxfreq = distinct_name_maxfreq,
      distinct_name_min_idf = distinct_name_min_idf,
      distinct_name_main_only = distinct_name_main_only,
      distinct_name_floor   = distinct_name_floor,
      distinct_name_floor_xstate = distinct_name_floor_xstate,
      overlap_maybe_floor = overlap_maybe_floor,
      name_comparator = name_comparator,
      addr_comparator = addr_comparator,
      jw_threshold    = jw_threshold,
      jw_p            = jw_p,
      substring_p     = substring_p,
      rules           = rules,
      geo_weights     = geo_weights,
      name_geo        = name_geo,
      prefer_primary  = prefer_primary,
      corroborate_name_below = corroborate_name_below,
      hold_inactive_inexact = hold_inactive_inexact
    ),
    class = "np_config"
  )
}

#' Default location-granularity credits
#'
#' The evidence weight for confirming two records share a location at each
#' granularity, used by the hierarchical geo score. The score takes the
#' \emph{maximum} applicable term ("how precisely is the location confirmed"),
#' so correlated fields are never double-counted and a redundant noisy field
#' (e.g. a wrong city when the ZIP already matches) cannot lower the score.
#'
#' Ordered strongest to weakest: full ZIP+4 (`zip9`), same street and suite
#' (`unit`), same street (`street` = number + body), 5-digit ZIP, matching PO
#' box, 3-digit ZIP (SCF region), city, state.
#'
#' `unit` sits just above `street` and below `zip9`: a confirmed suite in a
#' multi-tenant building is a more precise location than the street alone, but
#' it is not claimed to beat a full ZIP+4. It is credited only where the suite
#' is informative — see [np_addr_freq()] — and, because the terms combine with
#' `max()`, never subtracts when a suite is absent, differing, or shared by a
#' crowd. A weight vector without `unit` (one saved before this existed) falls
#' back to 0.97.
#'
#' @return A named numeric vector.
#' @export
np_default_geo_weights <- function() {
  c(zip9 = 1.00, unit = 0.97, street = 0.95, zip5 = 0.90, pobox = 0.90,
    zip3 = 0.55, city = 0.50, state = 0.20)
}

#' Default per-profile field weights
#'
#' Starting weights, richest-geo profiles lean less on the name. These are
#' deliberately hand-set defaults; the intended workflow is to *replace* them
#' with weights learned from a labelled training set (see [np_score()] method
#' `"em"` and the labelling-frame helpers).
#'
#' @return A named list suitable for the `weights` argument of [np_config()].
#' @export
np_default_weights <- function() {
  list(
    state            = c(name = 1.0),
    city_state       = c(name = 0.70, city = 0.30),
    county_state     = c(name = 0.70, county = 0.30),
    zip_city_state   = c(name = 0.55, zip5 = 0.25, city = 0.20),
    street_full      = c(name = 0.45, street = 0.25, zip5 = 0.15, city = 0.15),
    street_unit_full = c(name = 0.45, street = 0.22, unit = 0.06,
                         zip5 = 0.14, city = 0.13)
  )
}

#' @export
print.np_config <- function(x, ...) {
  cat("<np_config>\n")
  cat("  tiers:  YES >=", x$thresholds["yes"],
      " MAYBE >=", x$thresholds["maybe"], "\n")
  cat("  geo profiles weighted:", paste(names(x$weights), collapse = ", "), "\n")
  cat("  veto rules:", nrow(x$rules), "active\n")
  invisible(x)
}
