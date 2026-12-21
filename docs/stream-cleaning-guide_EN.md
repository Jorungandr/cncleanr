# Streaming large CSV files and resuming checkpoints

[中文](stream-cleaning-guide.md)

Install cncleanr 0.3.3 for the R examples. Run the CLI from the checkout root.

```r
library(cncleanr)
```

## Field configuration and first run

Each spec row declares a column, parser, source monetary unit and format.
Formats are native, ratio and percent_points, with native as the default.
Ratio retains numerical fractions and converts explicit percentages to fractions.
Percent_points divides bare values by 100 and retains values already carrying
`%` as fractions. Both ratio formats require an empty monetary unit. Currency
and magnitude markers in those fields produce review records.

The missing list supplies a character marker vector per column. Omission uses
the parser defaults.

```r
raw <- data.frame(
  id = c("0001", "0001", "0003", "0004"),
  amount = c("3", "bad", "保密", "4百元"),
  share = c("约15", "15%", "未填", "RMB15"),
  interval = c("大于3", "3-5", "-", "bad")
)
input <- tempfile(fileext = ".csv")
write.csv(raw, input, row.names = FALSE, fileEncoding = "UTF-8")
spec <- data.frame(
  column = c("amount", "share", "interval"),
  parser = c("number", "quantity", "range"),
  unit = c("百元", "", "千元"),
  format = c("native", "percent_points", "native")
)
spec$missing <- list(c("", "暂无", "保密"), c("", "暂无", "未填"), c("", "暂无", "-"))
output_dir <- tempfile("stream-run-")
paused <- clean_cn_csv_stream(input, spec, output_dir, id_column = "id",
  chunk_size = 2L, max_chunks = 1L)
stopifnot(paused$status == "paused", paused$rows == 2)
```

max_chunks limits batches in this call and defaults to processing through EOF.
chunk_size defaults to 10000. Temporary example paths may be removed when the
session ends. Supply your own CSV and output paths for persistent runs.

## Resume and inspect

```r
manifest <- clean_cn_csv_stream(input, spec, output_dir, id_column = "id",
  chunk_size = 2L, resume = TRUE)
stopifnot(manifest$status == "completed", manifest$rows == 4)
manifest$summary
small <- collect_cn_stream(output_dir)
stopifnot(identical(small$cleaned$share__value, c(.15, .15, NA, NA)))
stopifnot(identical(small$review$source_row, c(2L, 4L, 4L)))
```

For batch access use `walk_cn_stream(output_dir, function(batch, i) print(batch$summary))`.
collect_cn_stream loads all chunks into memory and suits small results. Large
runs can use the output files and manifest summaries directly. Working memory
depends mainly on batch size, field lengths and parsed results. Review order is
source record then field name. Repeated IDs retain each occurrence.

| Output | Purpose |
| --- | --- |
| cleaned.csv | Source fields, source positions, values, qualifiers/bounds and statuses |
| review.csv | Source position, ID, original field and reason for each failure |
| summary.csv / reasons.csv | Per-field outcome and reason counts |
| chunks/part-*.rds | Exact R objects for each batch |
| manifest.rds | Completion state, configuration, checksums, versions, runtime, times and sizes |

CSV uses commas and double-quote escaping, including quoted newlines. Select
UTF-8, GB18030 or latin1 through encoding. Invalid encoding, quoting and field
counts raise errors. Positions count CSV records. Monetary header conversion
produces yuan values. The summary unit retains the configured source header.

## Save configuration and use the command line

```r
config_file <- tempfile(fileext = ".rds")
saveRDS(list(spec = spec, id_column = "id", chunk_size = 2L, encoding = "UTF-8"), config_file)
cn_stream_verify(output_dir, manifest)
```

Substitute the input, locally saved configuration and output directory paths.

```sh
Rscript docs/stream-cleaning-cli.R input.csv config.rds output-directory
Rscript docs/stream-cleaning-cli.R input.csv config.rds output-directory --resume
```

Read configurations, manifests and chunk RDS files that you generated. The
manifest counts source records separately from summary field counts. Three
configured columns across 100000 records produce 300000 field values.

Chunk RDS files preserve R values and their attributes. CSV represents numbers
as text, so reading it back can introduce floating-point tail differences. Use
the chunk RDS files or collect_cn_stream results for exact comparisons.

## Recovery contract

Intermediate files live in output-directory.work and are published to
output-directory on completion. Resume checks input contents, configuration,
batch size, package version, workflow version and committed chunk checksums. It scans
the input again to locate the checkpoint, then continues processing. Calling
resume=TRUE on a completed run verifies outputs and returns its manifest.
Checkpoint and CSV export failures can be retried through this path.

output-directory.lock records the owner PID and host. Ordinary errors and R
interrupts release the lock. After forced process termination, inspect owner.txt
and confirm that the owning process ended before removing its stale lock and
resuming. Changed inputs/configurations use a new output path. Sources and cost
measurements are recorded in the [phase validation](stream-phase-validation-2026-11-15.md).


## 逐列验收与进度 · Quality and progress

可直接检查已完成任务。未指定的列使用 .default，省略 .default 则成功率门槛为 1、覆盖率门槛为 0。暂停任务不能按最终结果验收。任务摘要不含高频文本和原始复核行，完整明细见 review.csv。

Check completed jobs directly. Omitted fields inherit .default or the argument defaults. Paused jobs cannot pass final checks. Manifest audits omit frequent texts and raw review rows. See review.csv for individual failures.

```r
report <- cn_audit(manifest)
stopifnot(report$overall$review_records == 2)
cn_check(manifest, min_success = c(.default = .5, amount = .6))
cn_stream_verify(output_dir, deep = TRUE)
walk_cn_stream(output_dir, function(batch, i) print(cn_audit(batch)$overall))
```

`progress = function(event) message(event$stage, " ", event$rows)` 在检查点提交后及导出前运行。回调抛错后可用相同配置续跑。`compress = TRUE` 可压缩 RDS 分块，默认关闭。旧版完成目录可重新收集规则，未完成任务请在原版本续跑。

Progress callbacks run after each committed checkpoint and before export. Callback errors leave a resumable job. Compression applies to RDS batches only. Use the original package version to resume older partial jobs.
