# Multi-file and multi-sheet import with shared rules

When multiple CSV/TSV files or Excel worksheets share the same schema, reuse a single `cn_spec()` across files and isolate per-file errors so one bad file does not abort the whole batch.

## Runnable example (CSV)

```r
library(cncleanr)

rules <- cn_spec(
  column = c("amount", "growth"),
  parser = c("number", "number"),
  unit = c("万元", ""),
  format = c("native", "percent_points"),
  missing = list(growth = c("", "暂无"))
)

# Simulated monthly files (replace with your real paths)
d1 <- tempfile(fileext = ".csv")
d2 <- tempfile(fileext = ".csv")
writeLines(c("id,amount,growth", "001,3,15", "002,4万元,12%"), d1)
writeLines(c("id,amount,growth", "003,5,bad", "004,6,暂无"), d2)
files <- c(d1, d2)

results <- lapply(files, function(path) {
  tryCatch({
    res <- read_cn_table(path, rules, id_column = "id")
    res$cleaned$.source_file <- basename(path)
    if (nrow(res$review)) res$review$.source_file <- basename(path)
    list(ok = TRUE, file = path, result = res)
  }, error = function(e) {
    list(ok = FALSE, file = path, error = conditionMessage(e))
  })
})

# Separate succeeded and failed files so failures can be rerun individually
ok <- vapply(results, function(x) isTRUE(x$ok), logical(1))
cleaned_all <- do.call(rbind, lapply(results[ok], function(x) x$result$cleaned))
review_all <- do.call(rbind, lapply(results[ok], function(x) x$result$review))

print(cleaned_all)
print(review_all)
unlink(files)
```

## Excel multi-sheet

With `readxl` installed, replace `files` with a vector of sheet names and pass `sheet = s` inside the loop to reuse the same `rules`.
