# 多文件 / 多工作表共用规则导入流程

当多个 CSV/TSV 文件或 Excel 工作表具有相同字段结构时，可以共用一套 `cn_spec()`，逐文件清洗并隔离单文件失败，避免一个损坏文件中断整批任务。

## 可运行示例（CSV）

```r
library(cncleanr)

rules <- cn_spec(
  column = c("amount", "growth"),
  parser = c("number", "number"),
  unit = c("万元", ""),
  format = c("native", "percent_points"),
  missing = list(growth = c("", "暂无"))
)

# 构造两个模拟月度文件（实际场景替换为真实路径向量）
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

# 区分成功与失败文件（失败文件可单独修复重跑）
ok <- vapply(results, function(x) isTRUE(x$ok), logical(1))
cleaned_all <- do.call(rbind, lapply(results[ok], function(x) x$result$cleaned))
review_all <- do.call(rbind, lapply(results[ok], function(x) x$result$review))

print(cleaned_all)
print(review_all)
unlink(files)
```

## Excel 多工作表

若已安装 `readxl`，将 `files` 替换为工作表名向量，并在循环中传入 `sheet = s` 即可复用同一套 `rules`。
