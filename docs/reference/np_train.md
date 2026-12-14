<div id="main" class="col-md-9" role="main">

# Train a supervised match combiner

<div class="ref-description section level2">

Fits a classifier that maps the per-field similarity vector to a match
probability — the model consumed by `np_score()` `method = "model"`. The
built-in engine is logistic regression; any engine returning an object
with a `predict(obj, newdata, type = "response")` method can be
supplied.

</div>

<div class="section level2">

## Usage

<div class="sourceCode">

``` r
np_train(pairs, engine = "logit", features = attr(pairs, "cmp_cols"))
```

</div>

</div>

<div class="section level2">

## Arguments

-   pairs:

    A labelled `np_pairs` frame (see `np_label()`); rows with `NA` label
    are ignored.

-   engine:

    `"logit"` (default) or a function `(x, y)` returning a fitted model,
    where `x` is the similarity data frame and `y` is 0/1.

-   features:

    Similarity columns to use. Defaults to the compared fields.

</div>

<div class="section level2">

## Value

An `np_model` object usable as `np_score(..., model = )`. Alongside the
fit it carries `rank`, `n_terms` and `aliased` – the terms the fit
dropped as collinear, empty when there were none. `rank` and `n_terms`
are `NA` for a custom `engine` whose object has no `coef()` method.

</div>

<div class="section level2">

## Details

If the fit cannot estimate every term – because a similarity column is
constant in the labelled set, or two of them carry the same information
– `glm()` drops the collinear ones and the scores quietly stop depending
on them. `np_train()` reports that once, naming the dropped terms, with
a warning of class `np_rank_deficient`, and records `rank`, `n_terms`
and `aliased` on the model; `print()` shows them. The class is there so
a caller who expects the condition can muffle precisely it.

</div>

</div>
