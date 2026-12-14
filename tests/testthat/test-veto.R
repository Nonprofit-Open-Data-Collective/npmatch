make_pair <- function(name_x, name_y) {
  q <- np_normalize(np_query(data.frame(unique_entity_id = "1", name = name_x,
       state = "AK", stringsAsFactors = FALSE),
       c(.id = "unique_entity_id", name = "name", state = "state")))
  r <- np_normalize(np_reference(data.frame(ein = "1", name = name_y,
       state = "AK", stringsAsFactors = FALSE),
       c(.ein = "ein", name = "name", state = "state")))
  np_veto(np_score(np_compare(q, r, block = "state")))
}

test_that("generation is NOT vetoed by default (rule removed)", {
  expect_false(make_pair("KEN GRIFFEY JR", "KEN GRIFFEY SR")$veto)
  p <- make_pair("KEN GRIFFEY", "KEN GRIFFEY JR")
  expect_false(p$veto)
  expect_false(p$veto_soft)
})

test_that("disjoint embedded numbers are a hard veto", {
  p <- make_pair("IBEW LOCAL 32", "IBEW LOCAL 45")
  expect_true(p$veto)
  expect_match(p$veto_reason, "number_conflict")
})

test_that("matching embedded numbers do not veto", {
  p <- make_pair("IBEW LOCAL 45", "IBEW LOCAL 45")
  expect_false(p$veto)
})

test_that("differing trailing Roman numerals are a hard number veto", {
  p <- make_pair("SACRED HEART VILLAGE III", "SACRED HEART VILLAGE I INC")
  expect_true(p$veto)
  expect_match(p$veto_reason, "number_conflict")
  expect_true(make_pair("AASC HOUSING II INC", "AASC HOUSING I INC")$veto)
})

test_that("a Roman numeral agrees with the same Arabic number", {
  expect_false(make_pair("SACRED HEART VILLAGE III", "SACRED HEART VILLAGE III INC")$veto)
  expect_false(make_pair("SACRED HEART VILLAGE 3", "SACRED HEART VILLAGE III")$veto)
  expect_true(make_pair("SACRED HEART VILLAGE 4", "SACRED HEART VILLAGE III")$veto)
})

test_that("a numeral on one side only, or a one-word name, does not veto", {
  expect_false(make_pair("SACRED HEART VILLAGE", "SACRED HEART VILLAGE II")$veto)
  expect_false(make_pair("V", "X")$veto)
})

test_that(".np_trailing_roman reads only a final numeral token", {
  expect_identical(npmatch:::.np_trailing_roman(c("VILLAGE III", "LOUIS XIV", "VITAMIN ANGELS", "X", NA)),
                   c("3", "14", "", "", ""))
})

test_that("differing ordinals are a hard veto", {
  p <- make_pair("FIRST BAPTIST CHURCH", "SECOND BAPTIST CHURCH")
  expect_true(p$veto)
  expect_match(p$veto_reason, "ordinal_conflict")
})

test_that("differing directionals are a hard veto", {
  p <- make_pair("SOUTHWEST MISSOURI COUNCIL OF GOVERNMENTS",
                 "SOUTHEAST MISSOURI COUNCIL OF GOVERNMENTS")
  expect_true(p$veto)
  expect_match(p$veto_reason, "direction_conflict")
})

test_that("a directional on one side only does not veto", {
  p <- make_pair("NORTHWEST HEALTH SERVICES", "NORTHWEST HEALTH SERVICES")
  expect_false(p$veto)   # same directional -> fine
  p2 <- make_pair("HEALTH SERVICES", "NORTHWEST HEALTH SERVICES")
  expect_false(p2$veto)  # asymmetric -> not a conflict
})

test_that("np_veto_audit collects vetoed pairs and auto-labels hard ones FALSE", {
  q <- np_normalize(np_query(data.frame(unique_entity_id = c("1", "2"),
        name = c("SOUTHWEST MISSOURI COUNCIL", "KEN GRIFFEY"),
        state = "AK", stringsAsFactors = FALSE),
        c(.id = "unique_entity_id", name = "name", state = "state")))
  r <- np_normalize(np_reference(data.frame(ein = c("A", "B"),
        name = c("SOUTHEAST MISSOURI COUNCIL", "KEN GRIFFEY JR"),
        state = "AK", stringsAsFactors = FALSE),
        c(.ein = "ein", name = "name", state = "state")))
  p <- np_veto(np_score(np_compare(q, r, block = "state")))
  aud <- np_veto_audit(p)
  expect_s3_class(aud, "np_veto_audit")
  expect_true(all(c(".id", ".ein", "veto_rule", "severity", "label") %in% names(aud)))
  hard <- aud[aud$severity == "hard", ]
  expect_true(all(hard$label == FALSE))            # hard veto -> non-match
  expect_true(any(grepl("direction_conflict", aud$veto_rule)))
})

test_that("Tier-1 gate: for-profit form hard-vetoes, government soft-vetoes", {
  mk <- function(nm) {
    q <- np_normalize(np_query(data.frame(unique_entity_id = "1", name = nm,
         state = "AK", stringsAsFactors = FALSE),
         c(.id = "unique_entity_id", name = "name", state = "state")))
    r <- np_normalize(np_reference(data.frame(ein = "1", name = nm,
         state = "AK", stringsAsFactors = FALSE),
         c(.ein = "ein", name = "name", state = "state")))
    np_veto(np_score(np_compare(q, r, block = "state")))
  }
  fp <- mk("SUNRISE HOUSING PARTNERS LLC")
  expect_true(fp$veto)                                  # for-profit form -> hard
  expect_true(grepl("forprofit_form", fp$veto_reason))
  gv <- mk("METRO REGIONAL HOUSING AUTHORITY")
  expect_false(gv$veto)                                 # government -> soft, not hard
  expect_true(gv$veto_soft)
  expect_true(grepl("government_entity", gv$veto_soft_reason))
  ok <- mk("ALASKA CONSERVATION FOUNDATION")            # ordinary nonprofit: neither
  expect_false(ok$veto); expect_false(ok$veto_soft)
  cu <- mk("TRUSTEES OF COLUMBIA UNIVERSITY IN THE CITY OF NEW YORK")
  expect_false(cu$veto_soft)                            # "in the City of" != a municipality
  muni <- mk("CITY OF SPRINGFIELD PARKS DEPARTMENT")
  expect_true(muni$veto_soft)                           # leading "City of" IS government
})

test_that("legal-form rule is off by default but can be enabled", {
  cfg <- np_config(rules = rbind(np_default_rules(), np_rule_legal_form()))
  q <- np_normalize(np_query(data.frame(unique_entity_id = "1", name = "ACME INC",
       state = "AK", stringsAsFactors = FALSE),
       c(.id = "unique_entity_id", name = "name", state = "state")))
  r <- np_normalize(np_reference(data.frame(ein = "1", name = "ACME LLC",
       state = "AK", stringsAsFactors = FALSE),
       c(.ein = "ein", name = "name", state = "state")))
  p_off <- np_veto(np_score(np_compare(q, r, block = "state")))
  p_on  <- np_veto(np_score(np_compare(q, r, block = "state")), cfg)
  expect_false(p_off$veto)
  expect_true(p_on$veto)
})

test_that("an affiliate word the query lacks is a soft veto, wherever it sits", {
  p <- make_pair("RENT LAKE COLLEGE", "RENT LAKE COLLEGE FOUNDATION")
  expect_true(p$veto_soft); expect_match(p$veto_soft_reason, "affiliate_suffix")
  # ahead of a trailing legal form
  expect_true(make_pair("CASCADE MEDICAL CENTER", "CASCADE MEDICAL CENTER FOUNDATION INC")$veto_soft)
  # in the middle of the name
  expect_true(make_pair("SAINT JOSEPH HIGH SCHOOL INC", "SAINT JOSEPH HIGH SCHOOL ENDOWMENT FUND")$veto_soft)
})

test_that("no affiliate veto when the query carries the word, even cut short", {
  expect_false(make_pair("RENT LAKE COLLEGE FOUNDATION", "RENT LAKE COLLEGE FOUNDATION INC")$veto_soft)
  expect_false(make_pair("MUSEUM OF BLACK JOY FOUN", "MUSEUM OF BLACK JOY FOUNDATION")$veto_soft)
  expect_false(make_pair("BRIDGE BUILDERS COMMUNITY FOUNDATIONS", "BRIDGE BUILDERS COMMUNITY FOUNDATION")$veto_soft)
  # the reverse direction (query names the foundation) is not a veto
  expect_false(make_pair("NASHVILLE CHAMBER OF COMMERCE FOUNDATION", "NASHVILLE CHAMBER OF COMMERCE")$veto_soft)
  # a weak name match is left to the name-strength demotion
  expect_false(make_pair("RIVERSIDE ARTS", "WESTSIDE HISTORY FOUNDATION")$veto_soft)
})
