.np_addr_cols <- function(cmp_cols) {
  intersect(cmp_cols, c("street_key", "city", "county", "zip5", "street_unit_id"))
}

# argmax row per group. Returns integer row indices.
#
# `tiebreak` makes equal scores resolve by a stated key instead of by row
# position. Without it the winner among tied candidates is whichever the pair
# frame happened to list first, which is a property of how the pair set was
# assembled rather than of the data: reorder the reference, or generate the same
# pairs from a partitioned reference, and a different EIN is reported for the
# same query at the same score.
#
# Measured (pfmatch/dev/STATE-PARTITION-FINDINGS.md): a CA state slice against
# the full reference disagreed on the reported EIN for 25 identities, and 20 of
# them -- 80% -- had *identical* scores. Those 20 were decided by row order.
.np_argmax_by <- function(score, group, tiebreak = NULL) {
  ord <- if (is.null(tiebreak)) order(group, -score, na.last = TRUE)
         else order(group, -score, tiebreak, na.last = TRUE)
  keep <- !duplicated(group[ord])
  ord[keep]
}

# Full-name similarity (query full name vs candidate full name), for tie-breaking
# among candidates whose suffix-stripped name_key is identical (org vs its
# FOUNDATION/ASSOCIATION). Falls back to the name_key similarity if stringdist
# is unavailable.
.np_full_name_sim <- function(df, rows) {
  if (requireNamespace("stringdist", quietly = TRUE) &&
      !is.null(df$name_x) && !is.null(df$name_y)) {
    s <- stringdist::stringsim(df$name_x[rows], df$name_y[rows], method = "jw", p = 0.1)
    s[is.na(s)] <- 0; s
  } else df$name_sim[rows]
}

# Per-query overall pick + near-tie count. Candidates within `tie_band` of the
# top score are "close"; when there are >=2 close and all are >= `tie_high`, the
# tie is broken by full-name exactness (address is uninformative among several
# strong candidates, and full-name distinguishes an org from its
# FOUNDATION/ASSOCIATION where the stripped name_key cannot) instead of score.
.np_overall_summary <- function(df, tie_band, tie_high, tiebreak) {
  if (nrow(df) == 0)
    return(data.frame(.id = character(0), ov_row = integer(0),
                      n_close = integer(0), stringsAsFactors = FALSE))
  # `.ein` is the last sort key so that `ix[1]` -- the overall pick, and the one
  # that becomes the reported EIN -- is decided by a stated rule rather than by
  # where the pair happened to sit in the frame. See .np_argmax_by().
  ord <- if (is.null(df$.ein)) order(df$.id, -df$score)
         else order(df$.id, -df$score, df$.ein)
  grp <- split(ord, df$.id[ord])
  rows <- lapply(names(grp), function(id) {
    ix <- grp[[id]]                       # df rows for this id, score desc
    s <- df$score[ix]; top <- s[1]
    close <- ix[s >= top - tie_band]
    ov <- if (identical(tiebreak, "name") && length(close) >= 2 && top >= tie_high)
            close[which.max(.np_full_name_sim(df, close))] else ix[1]
    data.frame(.id = id, ov_row = ov, n_close = length(close), stringsAsFactors = FALSE)
  })
  do.call(rbind, rows)
}

# Prefer an EIN's own current legal name over a secondary record of another EIN.
#
# A "secondary" row matched through a name that is not the organisation's current
# legal identity: a DBA or matchdb `observed` alias, or any row of an inactive
# EIN. A "primary" row matched on its main name, is a legal name (matchdb
# `variant_class` legal, or untagged), and belongs to an active EIN (or the
# reference carries no active flag). When the overall pick is secondary and some
# other EIN has a primary row that matches at least as well by name and scores
# at least `min_score`, that EIN becomes the pick.
#
# Measured on the 1,502-query labelled set (matchdb unified-observed): the
# secondary pick lost on name to nobody -- it won on address. MARQUETTE
# UNIVERSITY went to a student section whose DBA is the university's name;
# RUTGERS to the foundation's observed name; BOYS AND GIRLS CLUB OF FLAGSTAFF and
# ORENDA WILDLIFE LAND TRUST to inactive records of a parent or predecessor.
# Returns the (possibly swapped) row per query and a swapped flag.
.np_col <- function(df, nm, fill = NA) if (is.null(df[[nm]])) rep(fill, nrow(df)) else df[[nm]]

.np_prefer_primary <- function(df, ov_row, min_score) {
  vc  <- as.character(.np_col(df, "variant_class_y"))
  ver <- toupper(as.character(.np_col(df, "name_ver_y")))
  act <- as.logical(.np_col(df, "bmf_active"))
  secondary <- (!is.na(vc) & vc %in% c("dba", "observed")) |
               (!is.na(ver) & ver == "DBA") | (!is.na(act) & !act)
  primary   <- (is.na(vc) | vc == "legal") & !is.na(ver) & ver == "MAIN" &
               (is.na(act) | act)
  swapped <- rep(FALSE, length(ov_row))
  sec_pick <- which(secondary[ov_row])
  if (!length(sec_pick)) return(list(row = ov_row, swapped = swapped))

  cand <- which(primary & !is.na(df$score) & df$score >= min_score)
  k <- match(df$.id[cand], df$.id[ov_row[sec_pick]])      # which secondary pick
  ok <- !is.na(k)
  cand <- cand[ok]; k <- k[ok]
  p <- ov_row[sec_pick[k]]
  ok <- df$.ein[cand] != df$.ein[p] & df$name_sim[cand] >= df$name_sim[p] - 1e-9
  cand <- cand[ok]; k <- k[ok]
  if (!length(cand)) return(list(row = ov_row, swapped = swapped))
  o <- order(k, -df$score[cand], df$.ein[cand])
  cand <- cand[o]; k <- k[o]
  first <- !duplicated(k)
  ov_row[sec_pick[k[first]]] <- cand[first]
  swapped[sec_pick[k[first]]] <- TRUE
  list(row = ov_row, swapped = swapped)
}

# Flag an overall pick whose EIN is inactive and has no legal name that equals
# the query name. Only the pick EIN's rows that were paired with the query are
# seen: every row must carry `bmf_active = FALSE` (a reference without the flag
# never fires), and none may be a main legal name whose normalised key equals
# the query's (`name_key_x == name_key_y`; a name similarity of 1 is not enough,
# since a token-subset match also scores 1).
# Measured on the 1,502-query labelled set (matchdb unified-observed): on top of
# prefer_primary it held 2 auto-accepts, both wrong, and no correct one.
.np_inactive_inexact <- function(df, ov_row) {
  out <- rep(FALSE, length(ov_row))
  if (!length(ov_row) || is.null(df$bmf_active) || is.null(df$.ein)) return(out)
  vc  <- as.character(.np_col(df, "variant_class_y"))
  ver <- toupper(as.character(.np_col(df, "name_ver_y")))
  act <- as.logical(df$bmf_active)
  same <- if (!is.null(df$name_key_x) && !is.null(df$name_key_y)) {
    kx <- toupper(trimws(df$name_key_x)); ky <- toupper(trimws(df$name_key_y))
    !is.na(kx) & !is.na(ky) & nzchar(kx) & kx == ky
  } else !is.na(df$name_sim) & df$name_sim >= 1 - 1e-9
  legal_exact <- (is.na(vc) | vc == "legal") & (is.na(ver) | ver == "MAIN") & same
  key  <- paste(df$.id, df$.ein, sep = "\r")
  pk   <- key[ov_row]
  rows <- key %in% pk
  inact <- tapply(!is.na(act[rows]) & !act[rows], key[rows], all)
  exact <- tapply(legal_exact[rows], key[rows], any)
  as.vector(inact[pk] %in% TRUE & !(exact[pk] %in% TRUE))
}

# Enumerate review/training candidates per query: the top-k by score plus the
# best name-only and best address-only pairs (the loosened views). Hard-vetoed
# pairs are dropped. Returns one tidy row per (.id, .ein) with display values,
# per-field similarities, and a `candidate_type` recording why it was surfaced.
# Shared by np_label_frame() and np_route().
.np_candidates <- function(pairs, k = 3, ids = NULL) {
  cmp_cols <- attr(pairs, "cmp_cols")
  df <- as.data.frame(pairs)
  if (!is.null(ids)) df <- df[df$.id %in% ids, , drop = FALSE]
  if (!is.null(df$veto)) df <- df[!df$veto, , drop = FALSE]
  if (nrow(df) == 0) return(df)

  df$name_sim <- if ("name_key" %in% names(df)) df$name_key else 0
  acols <- .np_addr_cols(cmp_cols)
  df$addr_sim <- if (length(acols)) rowMeans(df[, acols, drop = FALSE], na.rm = TRUE) else NA_real_

  ord <- order(df$.id, -df$score); d <- df[ord, , drop = FALSE]
  rk <- ave(seq_len(nrow(d)), d$.id, FUN = seq_along)
  top <- d[rk <= k, , drop = FALSE]; top$candidate_type <- paste0("top", rk[rk <= k])

  best_of <- function(col, tag) {
    idx <- .np_argmax_by(df[[col]], df$.id, df$.ein); b <- df[idx, , drop = FALSE]
    b$candidate_type <- tag; b
  }
  nm <- best_of("name_sim", "best_name")
  ad <- if (length(acols)) best_of("addr_sim", "best_addr") else df[0, , drop = FALSE]

  # Keep every generated feature/stat (drop only the internal row indices) so the
  # review layer can surface a curated block up front and append the rest.
  keep <- c(setdiff(names(df), c(".x", ".y")), "candidate_type")
  all <- rbind(top[keep], nm[keep], if (nrow(ad)) ad[keep] else NULL)

  key <- paste(all$.id, all$.ein, sep = "\r")
  agg <- tapply(all$candidate_type, key, function(v) paste(sort(unique(v)), collapse = "+"))
  all <- all[!duplicated(key), , drop = FALSE]
  all$candidate_type <- agg[paste(all$.id, all$.ein, sep = "\r")]
  all <- all[order(all$.id, -all$score), , drop = FALSE]
  rownames(all) <- NULL
  all
}

#' Select best matches per query record
#'
#' Reduces scored, vetoed candidate pairs to the best reference entity per query
#' record, and — because the useful MAYBE/NO review set is wider than a single
#' best guess — also surfaces the best match under two *loosened* views:
#'
#' * `overall` best by combined `score` (the primary decision),
#' * `name`    best by name similarity alone (address ignored beyond blocking),
#' * `addr`    best by address similarity alone (name ignored).
#'
#' When the three views disagree, that disagreement is itself signal for review.
#' Vetoed pairs are excluded from every "best" pick by default.
#'
#' @section Preferring a current legal name:
#' A reference can hold several records per EIN: the legal name, DBAs, and
#' (from matchdb) names observed in other sources, some of them for inactive
#' EINs. When the `overall` pick matched through a *secondary* record (a DBA
#' or observed name, or an inactive EIN) and a *different* EIN matches through
#' its active legal name at least as well on name similarity, scoring at least
#' the MAYBE threshold, the pick moves to that EIN. The swap is recorded in
#' `overall_primary_swap`, and [np_tier()] holds a swapped pick at MAYBE: the
#' evidence pointed two ways, so a reviewer confirms it. Turn this off with
#' `prefer_primary = FALSE` in [np_config()].
#'
#' The runner-up behind `overall_margin` is the best score of a *different*
#' EIN, so two records of the same EIN never count as a near-tie.
#'
#' @param pairs Scored + vetoed `np_pairs` (see [np_score()], [np_veto()]).
#' @param config An `np_config` (see [np_config()]). Used here: the
#'   tie-handling settings (`tie_band`, `tie_high`, `tiebreak`), which decide
#'   when the `overall` pick counts as a tie and how it is broken;
#'   `prefer_primary`; and the MAYBE threshold, which a swapped-to record
#'   must reach.
#' @param include_vetoed If `TRUE`, vetoed pairs remain eligible (recorded, not
#'   dropped). Default `FALSE`.
#' @return A one-row-per-query data frame of class `np_selection` with the chosen
#'   `overall_*` match and the alternative `name_*` / `addr_*` matches.
#' @export
np_select <- function(pairs, config = np_config(), include_vetoed = FALSE) {
  cmp_cols <- attr(pairs, "cmp_cols")
  df <- as.data.frame(pairs)
  if (is.null(df$veto_soft)) df$veto_soft <- FALSE
  if (is.null(df$veto_soft_reason)) df$veto_soft_reason <- NA_character_
  if (!include_vetoed && !is.null(df$veto)) df <- df[!df$veto, , drop = FALSE]

  df$name_sim <- if ("name_key" %in% names(df)) df$name_key else 0
  acols <- .np_addr_cols(cmp_cols)
  df$addr_sim <- if (length(acols)) rowMeans(df[, acols, drop = FALSE], na.rm = TRUE) else NA_real_

  ids <- unique(as.data.frame(pairs)$.id)
  pick <- function(score_col) {
    if (nrow(df) == 0) return(df[0, , drop = FALSE])
    idx <- .np_argmax_by(df[[score_col]], df$.id, df$.ein)
    df[idx, , drop = FALSE]
  }
  # overall pick, with near-tie flagging and the high-tie tiebreak rule
  osum <- .np_overall_summary(df, config$tie_band, config$tie_high, config$tiebreak)
  osum$primary_swap <- rep(FALSE, nrow(osum))
  if (!isFALSE(config$prefer_primary) && nrow(osum) && !is.null(df$.ein)) {
    mn <- config$thresholds[["maybe"]]
    sw <- .np_prefer_primary(df, osum$ov_row, if (is.null(mn)) 0 else mn)
    osum$ov_row <- sw$row; osum$primary_swap <- sw$swapped
  }
  ov <- if (nrow(df)) df[osum$ov_row, , drop = FALSE] else df[0, , drop = FALSE]
  nm <- pick("name_sim"); ad <- pick("addr_sim")

  g <- function(sub, col, id) sub[[col]][match(id, sub$.id)]
  out <- data.frame(.id = ids, stringsAsFactors = FALSE)
  out$name_x            <- g(ov, "name_x", ids)
  out$n_close           <- osum$n_close[match(ids, osum$.id)]
  out$tie               <- !is.na(out$n_close) & out$n_close >= 2

  out$overall_ein       <- g(ov, ".ein", ids)
  out$overall_name_y    <- g(ov, "name_y", ids)
  out$overall_score     <- g(ov, "score", ids)
  out$overall_name_sim  <- g(ov, "name_sim", ids)
  out$overall_addr_sim  <- g(ov, "addr_sim", ids)
  out$overall_veto_soft <- g(ov, "veto_soft", ids)
  out$overall_veto_reason <- g(ov, "veto_soft_reason", ids)
  out$overall_geo_stnum <- g(ov, "geo_stnum", ids)
  out$overall_primary_swap <- osum$primary_swap[match(ids, osum$.id)] %in% TRUE
  out$overall_inactive_inexact <- if (nrow(df) && !isFALSE(config$hold_inactive_inexact))
    .np_inactive_inexact(df, osum$ov_row)[match(ids, osum$.id)] %in% TRUE else
    rep(FALSE, length(ids))

  # runner-up margin: how far the best pick leads the next-best distinct entity.
  # A large margin = one clear winner; a small margin = genuine ambiguity.
  # "Distinct" is by EIN: a matchdb reference holds several rows per EIN (legal,
  # DBA and observed names), and a second row of the picked EIN is not a rival.
  if (!is.null(df$.ein) && nrow(df)) {
    pick_ein <- out$overall_ein[match(df$.id, ids)]
    other <- is.na(pick_ein) | df$.ein != pick_ein
    s2 <- if (any(other)) tapply(df$score[other], df$.id[other], max) else numeric(0)
  } else {
    ord2 <- order(df$.id, -df$score)
    d2 <- df[ord2, , drop = FALSE]
    rk <- stats::ave(seq_len(nrow(d2)), d2$.id, FUN = seq_along)
    s2 <- d2$score[rk == 2]; names(s2) <- d2$.id[rk == 2]
  }
  runner <- unname(s2[ids]); runner[is.na(runner)] <- 0
  out$runner_up_score <- runner
  out$overall_margin  <- out$overall_score - runner

  out$name_ein          <- g(nm, ".ein", ids)
  out$name_name_y       <- g(nm, "name_y", ids)
  out$name_score        <- g(nm, "name_sim", ids)

  out$addr_ein          <- g(ad, ".ein", ids)
  out$addr_name_y       <- g(ad, "name_y", ids)
  out$addr_score        <- g(ad, "addr_sim", ids)

  # do the loosened views agree with the overall pick?
  out$views_agree <- (is.na(out$name_ein) | out$name_ein == out$overall_ein) &
                     (is.na(out$addr_ein) | out$addr_ein == out$overall_ein)

  attr(out, "profile") <- attr(pairs, "profile")
  structure(out, class = c("np_selection", "data.frame"))
}
