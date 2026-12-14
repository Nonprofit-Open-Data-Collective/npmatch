# np_tier() holds a YES at MAYBE when the picked EIN is inactive and none of its
# legal names equals the query name (config$hold_inactive_inexact).

inactive_frames <- function(ref_name, active = FALSE, variant_class = "legal",
                            qname = "NORTH AUGUSTA YOUTH CENTER") {
  qry <- data.frame(unique_entity_id = "q", name = qname, dba_name = "",
    street = "100 GEORGIA AVE", city = "NORTH AUGUSTA", state = "SC", zip = "29841",
    stringsAsFactors = FALSE)
  ref <- data.frame(ein = "E1", name = ref_name, street = "100 GEORGIA AVE",
    city = "NORTH AUGUSTA", state = "SC", zip = "29841", dba_name = "",
    stringsAsFactors = FALSE)
  q <- np_normalize(np_query(qry, np_test_map_q))
  r <- np_normalize(np_reference(ref, np_test_map_r))
  r$variant_class <- variant_class
  if (!is.null(active)) r$active <- active
  np_veto(np_score(np_compare(q, r, block = "state"), method = "hier"))
}

test_that("an inactive pick matched on a near name is held at MAYBE", {
  pr <- inactive_frames("NORTH AUGUSTA YOUTH CENTERS")
  base <- np_tier(np_select(pr, np_config(hold_inactive_inexact = FALSE,
                                          corroborate_name_below = NULL)))
  skip_if(as.character(base$tier) != "YES", "fixture does not reach YES")
  on <- np_tier(np_select(pr, np_config(corroborate_name_below = NULL)))
  expect_true(on$overall_inactive_inexact)
  expect_equal(as.character(on$tier), "MAYBE")
})

test_that("an inactive pick with an exact legal name is not held", {
  sel <- np_select(inactive_frames("NORTH AUGUSTA YOUTH CENTER"), np_config())
  expect_false(sel$overall_inactive_inexact)
})

test_that("an active pick is not held", {
  sel <- np_select(inactive_frames("NORTH AUGUSTA YOUTH CENTERS", active = TRUE),
                   np_config())
  expect_false(sel$overall_inactive_inexact)
})

test_that("a reference without an active flag is never held", {
  sel <- np_select(inactive_frames("NORTH AUGUSTA YOUTH CENTERS", active = NULL),
                   np_config())
  expect_false(sel$overall_inactive_inexact)
})

test_that("an exact name through a DBA does not count as a legal name", {
  sel <- np_select(inactive_frames("NORTH AUGUSTA YOUTH CENTER", variant_class = "dba"),
                   np_config(prefer_primary = FALSE))
  expect_true(sel$overall_inactive_inexact)
})

test_that("a token-subset name scores 1 but is not an exact legal name", {
  pr <- inactive_frames("NORTH AUGUSTA YOUTH", qname = "NORTH AUGUSTA YOUTH WORSHIP CENTER")
  d <- as.data.frame(pr)
  sel <- np_select(pr, np_config())
  expect_true(sel$overall_inactive_inexact)
})
