# Exporting review tables and safe backfill

When `cncleanr` cannot safely parse a cell, it records `source_row`, `id`, `field`, `raw`, and `reason` in `result$review`. The example below shows how to backfill manual corrections and re-audit the data **without modifying the original source file**.

## Runnable example

```r
library(cncleanr)

raw_data <- data.frame(
  id = c("001", "002", "003"),
  amount = c("3万", "待核实", "5万"),
  stringsAsFactors = FALSE
)
rules <- cn_spec("amount", unit = "")

# 1. Clean once and export the review table
first <- clean_cn_table(raw_data, rules, id_column = "id")
review_path <- tempfile(fileext = ".csv")
utils::write.csv(first$review, review_path, row.names = FALSE, fileEncoding = "UTF-8")

# 2. Simulate manual edits (add a revised column to the exported table)
edited <- utils::read.csv(review_path, stringsAsFactors = FALSE, fileEncoding = "UTF-8")
edited$revised <- "4万"

# 3. Verify unique positions and original text before patching
patched <- raw_data
for (i in seq_len(nrow(edited))) {
  r <- edited$source_row[i]
  col <- edited$field[i]
  stopifnot(r >= 1L, r <= nrow(patched), col %in% names(patched))
  stopifnot(identical(as.character(patched[[col]][r]), as.character(edited$raw[i])))
  patched[[col]][r] <- edited$revised[i]
}

# 4. Re-clean and audit
final <- clean_cn_table(patched, rules, id_column = "id")
stopifnot(nrow(final$review) == 0L)
print(cn_audit(final)$overall)
unlink(review_path)
```
