#!/usr/bin/env Rscript
# ============================================================================
# build-groundtruth.R: rebuild the bundled label data from the label masters.
#
# npmatch_groundtruth stacks two tranches of query-level labels:
#   * dev_2026_08: the 1,502-query development benchmark (1,000 random + 502
#     hard), labeled in August 2026 and corrected in December 2026. Source:
#     data-dev/GROUNDTRUTH-MASTER-1502.csv.
#   * holdout_2026_12: 1,000 fresh SAM registrations, labeled blind in December
#     2026 to validate the frozen cascade (commit ffa67cf). Source:
#     data-dev/validation-2026-12/ (labels, adjudication, frozen NCCS picks).
# The same columns describe both; `tranche` separates them.
#
# npmatch_eval (the candidate frame for the 1,502) keeps its candidates, and its
# gt_* columns and is_gt_ein are refreshed from the corrected dev labels.
#
# Usage: Rscript dev/build-groundtruth.R   (from the package root)
# ============================================================================
suppressWarnings(suppressMessages(library(data.table)))
DD <- "C:/Users/jdlec/Dropbox (Personal)/00 - URBAN/00-GITHUB/npmatch/data-dev"
V  <- file.path(DD, "validation-2026-12")
d  <- function(x) gsub("[^0-9]", "", ifelse(is.na(x), "", x))
hy <- function(x) { x <- d(x); ifelse(nchar(x) == 9, paste0(substr(x, 1, 2), "-", substr(x, 3, 9)), "") }

# ---- dev tranche: the corrected master ----
M <- fread(file.path(DD, "GROUNDTRUTH-MASTER-1502.csv"), colClasses = "character", na.strings = NULL)
stopifnot(nrow(M) == 1502, !anyDuplicated(M$uei))
lg <- function(x) as.logical(ifelse(x %in% c("", "NA"), NA, x))
M[, `:=`(gt_is_match = lg(gt_is_match), gt_ein_in_bmf = lg(gt_ein_in_bmf),
         gt_ein_bmf_active = lg(gt_ein_bmf_active), screen_active = lg(screen_active))]
M[, tranche := "dev_2026_08"]

# ---- holdout tranche: primary labels + settled double-label + adjudication ----
L <- readRDS(file.path(V, "labels/ALL-LABELS.rds"))[role == "primary"]
stopifnot(nrow(L) == 1000)
dbl <- unique(readRDS(file.path(V, "labels/ALL-LABELS.rds"))[role != "primary", case_id])
L[, `:=`(method_detail = fifelse(case_id %in% dbl, "double_labeled", ""), notes = evidence)]
# V0194: the two labelers disagreed; settled at consolidation (a Puerto Rico
# conservation district, a unit of government)
L[case_id == "V0194", `:=`(gt_outcome_class = "not_a_nonprofit", gt_ein = "",
  method_detail = "double_labeled:settled",
  notes = "Soil and water conservation district, a unit of Puerto Rico government; settled between two labelers.")]
L[case_id == "V0200", method_detail := "double_labeled:settled"]
A <- fread(file.path(V, "labels/ADJUDICATION.csv"), colClasses = "character")
for (k in which(toupper(A$changed) == "TRUE"))
  L[case_id == A$case_id[k], `:=`(gt_outcome_class = A$final_outcome_class[k], gt_ein = A$final_ein[k],
    gt_confidence = A$final_confidence[k], method_detail = "adjudicated:changed", notes = A$reason[k])]
L[case_id %in% A$case_id[toupper(A$changed) != "TRUE"] & method_detail == "",
  method_detail := "adjudicated:kept"]

# EIN status in the NCCS unified BMF
idx <- as.data.table(readRDS(file.path(DD, "BMF-NAME-INDEX.rds")))[, .(e = d(ein), active)]
idx <- idx[, .(active = any(active %in% TRUE)), by = e]
L[, e9 := d(gt_ein)]
L[idx, on = "e9==e", bmf_active := i.active]
P <- fread(file.path(DD, "eval-rerun-2026-12/validation-1000/nccs/PICKS.csv"), colClasses = "character")
L <- merge(L, P[, .(case_id, algo_tier, algo_pick)], by = "case_id")
S <- fread(file.path(V, "SAMPLE-1000.csv"), colClasses = "character")[, .(case_id, legal_business_name)]
L <- merge(L, S, by = "case_id")

H <- L[, .(uei, sample_type = "random_screened", sam_name = legal_business_name,
  gt_is_match = gt_outcome_class == "in_bmf_match", gt_outcome_class, gt_ein = hy(gt_ein),
  gt_ein_in_bmf = !is.na(bmf_active), gt_ein_bmf_active = as.logical(bmf_active),
  gt_method = "blind_label", gt_method_detail = method_detail, gt_confidence,
  gt_notes = fifelse(is.na(notes), "", notes), screen_active = NA,
  algo_tier_at_label = algo_tier, algo_pick_ein_at_label = hy(algo_pick),
  labeled_by = "claude_labeler (blind) + claude_adjudicator", label_date = "2026-12-13",
  tranche = "holdout_2026_12")]
stopifnot(!any(H$uei %in% M$uei))

G <- rbind(M, H, use.names = TRUE)
setcolorder(G, c("uei", "tranche"))
G <- as.data.frame(G)
npmatch_groundtruth <- G
save(npmatch_groundtruth, file = "data/npmatch_groundtruth.rda", compress = "xz")

# ---- refresh the eval frame's label columns from the corrected dev labels ----
load("data/npmatch_eval.rda")
gtc <- c("gt_is_match", "gt_outcome_class", "gt_ein", "gt_ein_in_bmf", "gt_ein_bmf_active",
         "gt_method", "gt_method_detail", "gt_confidence", "gt_notes")
m <- match(npmatch_eval$uei, M$uei); stopifnot(!anyNA(m))
for (cc in gtc) npmatch_eval[[cc]] <- M[[cc]][m]
npmatch_eval$is_gt_ein <- as.integer(d(npmatch_eval$ein) == d(npmatch_eval$gt_ein) & nzchar(d(npmatch_eval$gt_ein)))
save(npmatch_eval, file = "data/npmatch_eval.rda", compress = "xz")

print(table(G$tranche, G$gt_outcome_class))
print(table(G$tranche, G$sample_type))
