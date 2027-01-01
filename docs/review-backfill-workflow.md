# 复核表导出与安全回填流程

`cncleanr` 遇到无法安全解析的单元格时，会在 `result$review` 中记录 `source_row`、`id`、`field`、`raw` 和 `reason`。以下示例演示如何在**不修改原始文件**的前提下安全回填人工修订并重新审计。

## 可运行示例

```r
library(cncleanr)

raw_data <- data.frame(
  id = c("001", "002", "003"),
  amount = c("3万", "待核实", "5万"),
  stringsAsFactors = FALSE
)
rules <- cn_spec("amount", unit = "")

# 1. 初次清洗并导出复核表
first <- clean_cn_table(raw_data, rules, id_column = "id")
review_path <- tempfile(fileext = ".csv")
utils::write.csv(first$review, review_path, row.names = FALSE, fileEncoding = "UTF-8")

# 2. 模拟人工修订（在原复核表上新增 revised 列）
edited <- utils::read.csv(review_path, stringsAsFactors = FALSE, fileEncoding = "UTF-8")
edited$revised <- "4万"

# 3. 回填前校验唯一定位与原文一致，防止错行覆盖
patched <- raw_data
for (i in seq_len(nrow(edited))) {
  r <- edited$source_row[i]
  col <- edited$field[i]
  stopifnot(r >= 1L, r <= nrow(patched), col %in% names(patched))
  stopifnot(identical(as.character(patched[[col]][r]), as.character(edited$raw[i])))
  patched[[col]][r] <- edited$revised[i]
}

# 4. 重新清洗并验证质量
final <- clean_cn_table(patched, rules, id_column = "id")
stopifnot(nrow(final$review) == 0L)
print(cn_audit(final)$overall)
unlink(review_path)
```
