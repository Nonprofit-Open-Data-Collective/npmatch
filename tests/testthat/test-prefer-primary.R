# np_select() prefers an EIN's current legal name over another EIN's alias or
# inactive record (config$prefer_primary), and np_tier() holds the swapped pick
# and uncorroborated weak names at MAYBE.

primary_frames <- function(ref, variant_class = NULL, active = NULL,
                           qname = "MARQUETTE UNIVERSITY",
                           qstreet = "1515 W WISCONSIN AVE", qzip = "53233") {
  qry <- data.frame(unique_entity_id = "q", name = qname, dba_name = "",
    street = qstreet, city = "MILWAUKEE", state = "WI", zip = qzip,
    stringsAsFactors = FALSE)
  q <- np_normalize(np_query(qry, np_test_map_q))
  r <- np_normalize(np_reference(ref, np_test_map_r))
  if (!is.null(variant_class)) r$variant_class <- variant_class
  if (!is.null(active)) r$active <- active
  np_veto(np_score(np_compare(q, r, block = "state"), method = "hier"))
}

# A student section whose DBA-as-name is the university's name sits at the
# query's address; the university's own legal record sits at a PO box.
marquette_ref <- function() data.frame(
  ein = c("SWE", "MU"),
  name = c("MARQUETTE UNIVERSITY", "MARQUETTE UNIVERSITY"),
  street = c("1515 W WISCONSIN AVE", "PO BOX 1881"),
  city = "MILWAUKEE", state = "WI", zip = c("53233", "53201"),
  dba_name = "", stringsAsFactors = FALSE)

test_that("an alias pick yields to another EIN's exact legal name, held at MAYBE", {
  pr <- primary_frames(marquette_ref(), variant_class = c("dba", "legal"),
                       active = c(TRUE, TRUE))
  off <- np_tier(np_select(pr, np_config(prefer_primary = FALSE)))
  expect_equal(off$overall_ein, "SWE")
  expect_false(off$overall_primary_swap)

  on <- np_tier(np_select(pr, np_config()))
  expect_equal(on$overall_ein, "MU")
  expect_true(on$overall_primary_swap)
  expect_equal(as.character(on$tier), "MAYBE")
})

test_that("an inactive pick yields to an active legal record of the same name", {
  pr <- primary_frames(marquette_ref(), variant_class = c("legal", "legal"),
                       active = c(FALSE, TRUE))
  sel <- np_select(pr, np_config())
  expect_equal(sel$overall_ein, "MU")
  expect_true(sel$overall_primary_swap)
})

test_that("no swap when the legal competitor matches less well by name", {
  ref <- marquette_ref(); ref$name[2] <- "MARQUETTE UNIVERSITY ALUMNI ASSOCIATION"
  pr <- primary_frames(ref, variant_class = c("dba", "legal"), active = c(TRUE, TRUE))
  sel <- np_select(pr, np_config())
  expect_equal(sel$overall_ein, "SWE")
  expect_false(sel$overall_primary_swap)
})

test_that("no swap when the legal competitor scores below the MAYBE threshold", {
  pr <- primary_frames(marquette_ref(), variant_class = c("dba", "legal"),
                       active = c(TRUE, TRUE))
  sel <- np_select(pr, np_config(thresholds = c(yes = 0.995, maybe = 0.99)))
  expect_equal(sel$overall_ein, "SWE")
})

test_that("no swap when the pick is itself a primary record", {
  pr <- primary_frames(marquette_ref(), variant_class = c("legal", "legal"),
                       active = c(TRUE, TRUE))
  sel <- np_select(pr, np_config())
  expect_equal(sel$overall_ein, "SWE")
  expect_false(sel$overall_primary_swap)
})

test_that("a reference without variant_class or active flags is unaffected", {
  pr <- primary_frames(marquette_ref())
  expect_equal(np_select(pr, np_config())$overall_ein,
               np_select(pr, np_config(prefer_primary = FALSE))$overall_ein)
})

test_that("the runner-up margin is measured against a different EIN", {
  # two rows of the same EIN (legal and observed name) and one weak rival
  ref <- data.frame(ein = c("MU", "MU", "OTHER"),
    name = c("MARQUETTE UNIVERSITY", "MARQUETTE UNIV", "MILWAUKEE ARTS CENTER"),
    street = c("1515 W WISCONSIN AVE", "1515 W WISCONSIN AVE", "1 MAIN ST"),
    city = "MILWAUKEE", state = "WI", zip = "53233", dba_name = "",
    stringsAsFactors = FALSE)
  pr <- primary_frames(ref, variant_class = c("legal", "observed", "legal"),
                       active = TRUE)
  sel <- np_select(pr, np_config())
  other <- max(pr$score[pr$.ein == "OTHER"])
  expect_equal(sel$overall_ein, "MU")
  expect_equal(sel$runner_up_score, other)
  expect_gt(sel$overall_margin, 0.05)
})

test_that("a weak name YES needs the house number to agree", {
  sel <- data.frame(.id = c("a", "b", "c", "d"),
    overall_score = 0.85, overall_margin = 0.20,
    overall_name_sim = c(0.85, 0.85, 0.95, NA),
    overall_geo_stnum = c(0, 1, 0, 0), stringsAsFactors = FALSE)
  t1 <- as.character(np_tier(sel, np_config())$tier)
  expect_equal(t1, c("MAYBE", "YES", "YES", "YES"))
  t0 <- as.character(np_tier(sel, np_config(corroborate_name_below = NULL))$tier)
  expect_equal(t0, rep("YES", 4))
})
