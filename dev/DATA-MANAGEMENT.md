# npmatch data management

npmatch does **not** bundle data — the reference files are large (BMF ≈ 1.6 GB
active / 3.4 GB unified) and versioned on their own cadence. This note describes
how source, derived, and output data are organised, what is built during a run,
and what is reusable vs. ephemeral.

> **The default reference path is now matchdb**, which publishes compiled
> reference bundles (with `name_freq`, `token_idf`, `ref_index` and `addr_freq`
> precomputed and signature-stamped) and handles alias enumeration — the names
> an EIN has actually been recorded under, not only its legal one.
> `matchdb::md_reference("active-observed", fetch = "missing")` returns an
> object `np_cascade()` and `np_run_batches()` accept as `reference` directly.
> Everything below is the build-it-yourself path: use it for a vintage, slice or
> schema matchdb does not publish, and for the SAM query side, which is still
> per-run and still needs `np_prepare_sam()`.

## Three tiers of data

| Tier | What | Lifecycle | Tracked in git? |
|---|---|---|---|
| **A. Source snapshots** | Raw BMF + SAM extracts | Downloaded, versioned, immutable | No — archived externally |
| **B. Derived assets** | Normalized reference + IDF / frequency tables | Built **once** per source vintage, reused | No — rebuildable from A |
| **C. Run outputs** | Crosswalks, evaluation frames, run reports | Per run | Small ones optionally |

## Folder layout

Resolved from `getOption("npmatch.data")` → `NPMATCH_DATA` env var → `~/npmatch-data`.
Create it with `np_data_init()`; address it with `np_data_path()`.

```
<data-root>/
  raw/          bmf_<vintage>.csv, sam_<yyyymm>.dat            (Tier A)
  normalized/   reference-<vintage>.rds, token_idf-<vintage>.rds, name_freq-<vintage>.rds  (Tier B)
  results/      crosswalk-<run>.csv, eval-frame-<run>.csv, run-report-<run>.md             (Tier C)
  MANIFEST.csv  provenance: source, url, download_date, md5, row_count
```

`np_manifest_add()` records each asset (auto-fills md5 + row count from a path);
`np_manifest()` reads the table. This is what makes a run reproducible:
documentation can cite exact vintages and a colleague can verify identical bytes.

## Sources & fetching

* **BMF** — NCCS catalog (already cleaned/geocoded; pick a vintage):
  <https://nccs.urban.org/nccs/catalogs/catalog-bmf.html>
* **SAM** — historical monthly public extract:
  <https://sam.gov/data-services/Entity%20Registration/Public%20-%20Historical>
  **SAM is raw**: it must be filtered to nonprofits using the flags in
  `dev/prototype/IDENTIFY-NONPROFITS.R`, and its column headers lower-cased /
  underscored, before it can be mapped with `np_map_sam()`. (BMF ≈ ready to
  normalize; SAM ≈ needs preprocessing first.)

Two modes: **pinned** (download the archived snapshot used in the docs for
exact reproducibility) and **fresh** (pull the latest to check for updates).

Helpers (`R/fetch.R`):

* `np_source_urls()` — registry of pinned archive URLs + fresh source pages.
* `np_fetch(url, dest)` — download (large-file friendly), records to the manifest.
* `np_fetch_bmf(which=)` — pinned BMF (`"unified"`/`"processed"`/`"dictionary"`).
* `np_fetch_sam(url=)` — pinned or user-supplied SAM extract.
* `np_read_sam()` / `np_sam_layout()` — read the headerless pipe-delimited `.dat`.
* `np_flag_nonprofits()` / `np_prepare_sam()` — filter SAM to nonprofits
  (`BUS TYPE STRING` contains `A8`/`BZ`/`2U`/`A7`) and write the ready-to-match subset.

**Archive host (NCCS S3):** `https://nccsdata.s3.dualstack.us-east-1.amazonaws.com/crosswalks/npmatch/`.
All six pinned archive files listed by `np_source_urls()` are public (each
returned HTTP 200 when checked on 2026-10-27): `bmf_2026_01_processed.csv`,
`bmf_unified_geocoded.csv`, `bmf_2026_01_data_dictionary.csv`,
`SAM_PUBLIC_MONTHLY_V2_20251102.dat`, `TRAINING-PAIRS-1502.csv` and
`TRAINING-PAIRS-FULL-1502.csv`.

## Incremental matching (differencing)

`np_diff_unmatched(fresh, crosswalk)` returns only the source records **not
already matched**, so a refreshed extract re-matches just the new/unresolved
residual instead of the whole file:

```r
sam   <- np_prepare_sam(np_fetch_sam())          # fresh nonprofits
xwalk <- read.csv(np_data_path("results", "crosswalk-latest.csv"))
todo  <- np_diff_unmatched(sam, xwalk)           # drop already-matched UEIs
res   <- np_cascade(todo, reference)             # match only the residual
# append res's YES/MAYBE picks to the crosswalk, write a new dated crosswalk
```

A record counts as already matched if its key appears in the crosswalk with a
status in `matched_values` (default `YES`). Pass `matched_values=c("YES","MAYBE")`
to also re-run review-pending cases against a refreshed reference; with no
status column, any appearance counts as matched. Keys are auto-detected
(`uei` / `UNIQUE ENTITY ID` / `unique_entity_id` / `.id`).

## What a run builds (asset inventory)

`np_normalize()` adds ~19 derived columns **inside** the reference/query data
frame — `name_key`, `name_gen/nums/ord/dir/form`, `dba_key`, `division_key`,
`street_key/num/name/type`, `is_po_box`, `zip3/zip9`, `state_abb`. Nothing is
hashed; blocking is IDF-weighted **tokenization** computed on the fly.

| Asset | Built by | Cost | Reusable? |
|---|---|---|---|
| Normalized reference | `np_normalize(np_reference())` | High (millions of rows) | **Yes** — cache to `normalized/` |
| `token_idf` (per-token IDF) | `np_token_idf(name_key)` | Medium | **Yes** — cache |
| `name_freq` (distinctiveness) | `np_name_freq(name_key)` | Medium | **Yes** — cache |
| Blocking index (tokenized reference) | `np_ref_index(reference)` | Medium | **Yes** — reuse across passes and batches |
| `addr_freq` (address sharing) | `np_addr_freq(street_key, zip5, street_unit_id, name_key)` | Medium | **Yes** — cache; count over the whole reference |
| Normalized query | `np_normalize(np_query())` | Low | rebuild each run |
| Candidate pairs / features / scores | `np_block`/`np_compare`/`np_score` | High | **Ephemeral** — except `attr(res,"pairs")`, the scored union that feeds the review frame + training table |

### Reusing cached assets

`np_cascade()` skips the costly work when it is handed the cached assets, which
turns the ~hour normalization into a one-time cost:

* An already-normalized `reference` (one that has a `name_key` column) is used
  as is rather than normalized again.
* `name_freq`, `token_idf`, `ref_index` and `addr_freq` are optional arguments;
  each is computed from the reference only when `NULL`. An `addr_freq` passed
  explicitly must come from `np_addr_freq()`; anything else is rejected rather
  than silently recounted.
* `addr_freq` is counted in one pass over the **whole** reference, never per
  block — a per-block table sees only the tenants in that slice, and so
  under-reports every shared address.
* `ref_index` is built once per call and reused across every pass.
  `np_run_batches()` passes all four to each batch, so a large reference is
  normalized and tokenized once for the whole run. Give it `cache = "<path>.rds"`
  and it saves the normalized reference and all four tables there, reloading them
  on the next run; a cache written before one of the tables existed gains it on
  its next use.
* A matchdb reference bundle already carries all four, and an argument you pass
  explicitly wins over the bundle copy. The bundle signature stamp is checked
  against the installed normalizer first, so one built by a different normalizer
  errors instead of matching on stale keys.

```r
ref <- np_normalize(np_reference(bmf))
res <- np_cascade(todo, ref,
                  name_freq = np_name_freq(ref$name_key),
                  token_idf = np_token_idf(ref$name_key),
                  ref_index = np_ref_index(ref),
                  addr_freq = np_addr_freq(ref$street_key, ref$zip5,
                                           ref$street_unit_id, ref$name_key))
```

## Run report

`np_run_report(res, inputs=, timings=, outputs=, reference=)` assembles a
Markdown report from a cascade result (reads `attr(res,"stages")` and
`attr(res,"pairs")`, so no labelled truth set is required):

1. **Provenance** — version, config, input files + vintages.
2. **Matching process** — per-pass cascade table, avg candidates per org, how
   matches were formed (match-type + `name_ver_x` × `name_ver_y` cross-tab).
3. **Outcome** — YES / MAYBE / NO with margins and vetoes.
4. **Operations** — timings, files written.
5. **Next stage** — the MAYBE review queue and where the LLM prompts come from
   (`np_as_prompts(np_route(res))`).

## Roadmap

1. ~~Folder convention + manifest + path accessors~~ — `R/assets.R`.
2. ~~`np_run_report()`~~ — `R/report.R`.
3. Cascade caching (skip-if-normalized; optional `name_freq`/`token_idf` args).
4. ~~Fetch/preprocess helpers + incremental diff~~ — `R/fetch.R`.
