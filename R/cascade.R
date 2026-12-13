#' Default progressive blocking passes
#'
#' The tight-to-loose blocking cascade used by [np_cascade()]. Each pass is a
#' list with a `name`, a human-readable `desc` (the decision criterion, shown in
#' the stage report), and `args` passed to [np_block()]. Earlier passes are cheap
#' and high-precision; later passes are looser and only run on the residual
#' (queries not yet auto-accepted).
#'
#' The first tier is four **exact** passes that exploit both the legal name and
#' the DBA on each side (name==name, name==dba, dba==name, dba==dba), then
#' name-token blocking within state, then a cross-state token pass for the
#' firm-vs-establishment case.
#'
#' @return A list of pass specifications.
#' @export
np_default_passes <- function() {
  ex <- function(name, desc, x, y)
    list(name = name, desc = desc,
         args = list(by_x = c("state", x), by_y = c("state", y), token = FALSE))
  list(
    ex("exact-name",     "name == name (exact, same state)", "name_key", "name_key"),
    ex("exact-name-dba", "name == dba  (exact, same state)", "name_key", "dba_key"),
    ex("exact-dba-name", "dba == name  (exact, same state)", "dba_key",  "name_key"),
    ex("exact-dba-dba",  "dba == dba   (exact, same state)", "dba_key",  "dba_key"),
    list(name = "token-state", desc = "shared name token, same state",
         args = list(by = "state", token = TRUE, max_ref_freq = 25000,
                     min_pair_idf = 8)),
    list(name = "token-concat", desc = "shared token incl. de-spaced compound, same state",
         args = list(by = "state", token = TRUE, concat_adjacent = TRUE,
                     max_ref_freq = 25000, min_pair_idf = 8)),
    list(name = "token-crossstate", desc = "shared name token, any state",
         args = list(by = NULL, token = TRUE, max_ref_freq = 5000,
                     min_pair_idf = 8))
  )
}

# Compact description of the scoring decision criteria for the stage report.
.np_criteria <- function(config, method, profile) {
  th <- config$thresholds
  head <- sprintf("YES>=%.2f  MAYBE>=%.2f  margin>=%.2f",
                  th[["yes"]], th[["maybe"]], config$min_margin)
  if (method == "hier") {
    ng <- config$name_geo; gw <- config$geo_weights
    body <- sprintf("score = %.2f*name + %.2f*geo;  geo = max(%s)",
                    ng[["name"]], ng[["geo"]],
                    paste(sprintf("%s=%.2f", names(gw), gw), collapse = ", "))
  } else if (method == "weighted") {
    w <- config$weights[[profile]]
    body <- sprintf("weighted sum [%s]: %s",
                    profile, paste(sprintf("%s=%.2f", names(w), w), collapse = ", "))
  } else {
    body <- sprintf("method = %s", method)
  }
  c(head, body)
}

#' Match with a progressive blocking cascade
#'
#' Runs [np_block()] -> [np_compare()] -> [np_score()] -> [np_veto()] pass by
#' pass, tight to loose. After each pass, queries that reached the YES tier are
#' removed from the pending set, so each successive (more expensive) pass only
#' processes the harder residual. Candidate pairs are scored once; the final
#' [np_select()] / [np_tier()] run over the de-duplicated union, so a match found
#' by a looser pass still competes on equal footing (and the runner-up margin is
#' computed across all of a query's candidates).
#'
#' @section When a reference has several records per EIN:
#' A matchdb reference can hold several records for one EIN: legal-name
#' versions, DBAs, and names observed in other sources, often at the same
#' address. Each pass scores every record, and its own YES decisions see all of
#' them. The final union keeps **one record per query and EIN**: the one from
#' the earliest pass that found the EIN, and within that pass the first record
#' listed. A December 2026 test of the alternatives (best-scoring record, legal
#' record first, legal first unless another record wins by a margin) found that
#' each added 1–4 wrong auto-accepts on the 1,502-case benchmark for about half
#' a point of auto recall, mostly by lifting an inactive or wrong EIN whose name
#' version matched the query exactly. A plain BMF reference has one record per
#' EIN, and its DBA is compared on that same record, so none of this applies.
#'
#' With `verbose = TRUE` it reports the scoring method and decision criteria
#' once, then per stage: candidates generated, YES / MAYBE / NO found, how many
#' were resolved, how many remain pending, and the median YES margin.
#'
#' @param query Raw data frame or `np_query`.
#' @param reference Raw data frame, `np_reference`, or a matchdb reference: the
#'   list that `matchdb::md_compile()` or `matchdb::md_reference()` returns.
#'   From a matchdb reference, npmatch takes the frame and whichever of
#'   `name_freq`, `token_idf`, `ref_index` and `addr_freq` it carries;
#'   arguments you pass explicitly take precedence. It is refused if its
#'   normalizer signature differs from the installed one. matchdb itself is not
#'   needed.
#' @param config An [np_config()].
#' @param method Scoring method for [np_score()] (default `"hier"`).
#' @param passes A list of pass specs (see [np_default_passes()]).
#' @param verbose Print the per-stage report. Default `TRUE`.
#' @param query_map,reference_map Schema maps for raw inputs.
#' @param name_freq,token_idf Optional pre-computed reference tables from
#'   [np_name_freq()] / [np_token_idf()]. Supply them (together with an
#'   already-normalized `reference`) to reuse a one-time normalization across many
#'   calls — e.g. from a batched driver ([np_run_batches()]). Computed from the
#'   reference when `NULL`.
#' @param ref_index Optional precomputed [np_ref_index()] blocking index. Built
#'   once from the reference when `NULL` and reused across every pass (and, via
#'   [np_run_batches()], every batch), so a large reference is tokenized once
#'   rather than per pass.
#' @param addr_freq Optional precomputed [np_addr_freq()] table: how many
#'   reference records share each address and suite, and what kind of place
#'   each shared address is. Counted over the whole reference when `NULL`.
#'   Pass one counted over the full reference when `reference` is only part of
#'   it (one state, say), so crowded addresses are not under-counted.
#' @return An `np_tiered` result with a `pass` column recording which pass
#'   produced each query's chosen match. A per-stage summary is attached as
#'   `attr(result, "stages")`; the scored candidate union as `attr(result, "pairs")`.
#' @export
np_cascade <- function(query, reference, config = np_config(), method = "hier",
                       passes = np_default_passes(), verbose = TRUE,
                       query_map = np_map_sam(), reference_map = np_map_bmf(),
                       name_freq = NULL, token_idf = NULL, ref_index = NULL,
                       addr_freq = NULL) {
  u <- .np_unpack_reference(reference, name_freq = name_freq, token_idf = token_idf,
                            ref_index = ref_index, addr_freq = addr_freq)
  reference <- u$reference; name_freq <- u$name_freq; token_idf <- u$token_idf
  ref_index <- u$ref_index; addr_freq <- u$addr_freq
  if (!inherits(query, "np_query"))         query <- np_query(query, query_map)
  if (!inherits(reference, "np_reference")) reference <- np_reference(reference, reference_map)
  q <- np_normalize(query)
  # Reuse an already-normalized reference (skip the costly re-normalize) so a
  # batched driver can normalize the BMF once and feed it to every batch.
  r <- if (is.null(reference$name_key)) np_normalize(reference) else reference
  q$.id <- as.character(q$.id)
  if (is.null(name_freq)) name_freq <- np_name_freq(r$name_key)  # distinctiveness reference
  # one pass over the whole reference, not once per block: a per-block table
  # would count tenants in a slice and under-report every shared address
  if (is.null(addr_freq)) addr_freq <- .np_ref_addr_freq(r)
  if (is.null(token_idf)) token_idf <- np_token_idf(r$name_key)  # per-token IDF for overlap recovery
  if (is.null(ref_index)) ref_index <- np_ref_index(r)           # tokenize reference ONCE, reuse across passes

  pending <- unique(q$.id)
  acc <- list(); stages <- list(); cmp_cols <- NULL; profile <- NULL
  say <- function(...) if (verbose) message(sprintf(...))

  crit <- .np_criteria(config, method, np_detect_geo(q))
  say("np_cascade: method = %s | %s", method, crit[[1]])
  say("  %s", crit[[2]])

  for (p in passes) {
    if (!length(pending)) break
    q_sub <- q[q$.id %in% pending, , drop = FALSE]
    if (!nrow(q_sub)) break

    blk <- do.call(np_block, c(list(q_sub, r), p$args, list(ref_index = ref_index)))
    if (!nrow(blk)) {
      say("  [%-16s] %-32s     0 candidates", p$name, p$desc); next
    }
    blk$.x <- match(q_sub$.id[blk$.x], q$.id)          # remap to full-query rows

    pr <- np_veto(np_score(np_compare(q, r, config, candidates = blk,
                                      name_freq = name_freq, token_idf = token_idf,
                                      addr_freq = addr_freq),
                           config, method = method))
    if (is.null(cmp_cols)) { cmp_cols <- attr(pr, "cmp_cols"); profile <- attr(pr, "profile") }
    df <- as.data.frame(pr); df$pass <- p$name
    acc[[p$name]] <- df

    sel <- np_tier(np_select(pr, config), config)
    t <- table(factor(as.character(sel$tier), c("YES", "MAYBE", "NO")))
    yes_ids <- as.character(sel$.id[as.character(sel$tier) == "YES"])
    med_margin <- stats::median(sel$overall_margin[as.character(sel$tier) == "YES"], na.rm = TRUE)
    pending <- setdiff(pending, yes_ids)

    say("  [%-16s] %-32s %5s cand -> %4d YES  %4d MAYBE  %4d NO | resolved %d, pending %d, med YES margin %.2f",
        p$name, p$desc, format(nrow(blk), big.mark = ","),
        t[["YES"]], t[["MAYBE"]], t[["NO"]], length(yes_ids), length(pending),
        ifelse(is.nan(med_margin), NA_real_, med_margin))
    stages[[p$name]] <- data.frame(
      pass = p$name, criteria = p$desc, candidates = nrow(blk),
      yes = t[["YES"]], maybe = t[["MAYBE"]], no = t[["NO"]],
      resolved = length(yes_ids), pending = length(pending),
      median_yes_margin = ifelse(is.nan(med_margin), NA_real_, med_margin),
      stringsAsFactors = FALSE)
  }
  if (!length(acc)) stop("No candidate pairs were generated by any pass.", call. = FALSE)

  union <- as.data.frame(data.table::rbindlist(acc, fill = TRUE))
  union <- union[!duplicated(paste(union$.id, union$.ein)), , drop = FALSE]  # keep tightest pass
  attr(union, "cmp_cols") <- cmp_cols
  attr(union, "profile")  <- profile
  class(union) <- c("np_pairs", "data.frame")

  res <- np_tier(np_select(union, config), config)
  ord <- match(paste(res$.id, res$overall_ein), paste(union$.id, union$.ein))
  res$pass <- union$pass[ord]
  if (!is.null(union$bmf_active)) res$bmf_active <- union$bmf_active[ord]  # unified-BMF flag
  ft <- table(factor(as.character(res$tier), c("YES", "MAYBE", "NO")))
  say("  final: %d YES | %d MAYBE | %d NO over %d/%d queries",
      ft[["YES"]], ft[["MAYBE"]], ft[["NO"]], nrow(res), nrow(q))

  attr(res, "stages") <- do.call(rbind, stages)
  attr(res, "pairs")  <- union
  attr(res, "config") <- config
  res
}

# A matchdb reference: md_compile() returns one of class "md_reference" and
# md_reference() a plain list of the same shape, so recognise it by shape. No
# matchdb code is called.
.np_is_md_reference <- function(x) {
  is.list(x) && !is.data.frame(x) && is.data.frame(x$reference)
}

# Split a reference argument into the frame and its precomputed tables. A plain
# frame passes through untouched. From a matchdb reference, explicit arguments
# win over the tables it carries, and a reference built by another normalizer is
# refused: its derived columns and statistics would not match this run's keys.
.np_unpack_reference <- function(reference, name_freq = NULL, token_idf = NULL,
                                 ref_index = NULL, addr_freq = NULL) {
  if (.np_is_md_reference(reference)) {
    sig <- reference$stamp$normalize_signature
    if (!is.null(sig) && !identical(as.character(sig),
                                    npnormalize::np_normalize_signature())) {
      stop(sprintf(paste0("this matchdb reference was built by normalizer %s; the ",
                          "installed one is %s. Recompile or republish it."),
                   .np_sig_label(sig),
                   .np_sig_label(npnormalize::np_normalize_signature())),
           call. = FALSE)
    }
    name_freq <- name_freq %||% reference$name_freq
    token_idf <- token_idf %||% reference$token_idf
    ref_index <- ref_index %||% reference$ref_index
    addr_freq <- addr_freq %||% reference$addr_freq
    reference <- reference$reference
  }
  if (!is.null(addr_freq) && !inherits(addr_freq, "np_addr_freq"))
    stop("addr_freq must come from np_addr_freq()", call. = FALSE)
  list(reference = reference, name_freq = name_freq, token_idf = token_idf,
       ref_index = ref_index, addr_freq = addr_freq)
}

# Address sharing over a normalized reference, counted once over all of it.
.np_ref_addr_freq <- function(r) {
  np_addr_freq(r$street_key, r$zip5, r$street_unit_id, r$name_key)
}
