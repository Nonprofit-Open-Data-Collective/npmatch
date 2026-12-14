test_that("the ground truth holds two separable tranches", {
  g <- npmatch_groundtruth
  expect_equal(nrow(g), 2502)
  expect_equal(as.vector(table(g$tranche)[c("dev_2026_08", "holdout_2026_12")]), c(1502, 1000))
  expect_false(anyDuplicated(g$uei) > 0)
  expect_setequal(unique(g$sample_type[g$tranche == "dev_2026_08"]), c("random", "hard"))
  expect_true(all(g$sample_type[g$tranche == "holdout_2026_12"] == "random_screened"))
  expect_identical(g$gt_is_match, g$gt_outcome_class == "in_bmf_match")
})

test_that("the eval frame covers the dev tranche and agrees with its labels", {
  g <- npmatch_groundtruth[npmatch_groundtruth$tranche == "dev_2026_08", ]
  e <- npmatch_eval
  expect_true(all(e$uei %in% g$uei))
  m <- match(e$uei, g$uei)
  expect_identical(e$gt_ein, g$gt_ein[m])
  expect_identical(e$gt_outcome_class, g$gt_outcome_class[m])
})
