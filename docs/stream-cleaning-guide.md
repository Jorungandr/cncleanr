# 大文件流式清洗与检查点恢复

[English](stream-cleaning-guide_EN.md)

R 示例需安装 cncleanr 0.3.3。命令行脚本从仓库根目录运行。

```r
library(cncleanr)
```

## 字段配置与第一次运行

每行 spec 指定列名、解析方式、源金额单位和格式。format 可选 native、ratio、
percent_points，默认 native。ratio 保留已表示为比例的数值，显式 `%` 会得到比例值。
percent_points 把裸数值除以 100，已带 `%` 的值按原比例保留。两种比例格式要求
金额 unit 为空，遇到货币或数量级单位会进入复核。

missing 是每列的字符向量列表，指定后使用这份缺失标记。省略时沿用解析器默认值。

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

max_chunks 用于本次调用的批次数量控制，默认持续处理到文件结束。默认 chunk_size
为 10000。上例临时路径可能在会话结束时清理，实际使用时填自己的 CSV 和输出路径。

## 继续运行与查看结果

```r
manifest <- clean_cn_csv_stream(input, spec, output_dir, id_column = "id",
  chunk_size = 2L, resume = TRUE)
stopifnot(manifest$status == "completed", manifest$rows == 4)
manifest$summary
small <- collect_cn_stream(output_dir)
stopifnot(identical(small$cleaned$share__value, c(.15, .15, NA, NA)))
stopifnot(identical(small$review$source_row, c(2L, 4L, 4L)))
```

只需逐批处理时，可用 `walk_cn_stream(output_dir, function(batch, i) print(batch$summary))`。
collect_cn_stream 会把所有分块加载进内存，适合较小结果。大文件直接使用输出文件
和 manifest 的汇总。流式处理的工作内存主要由批次、字段长度和解析结果决定。
复核顺序为源数据记录位置，再按字段名排列，重复 ID 保留每次出现的位置。

| 输出 | 用途 |
| --- | --- |
| cleaned.csv | 原始字段、源记录位置、数值、限定词／边界和状态 |
| review.csv | 每个失败字段的源记录位置、ID、原文和原因 |
| summary.csv / reasons.csv | 每列的解析状态和失败原因计数 |
| chunks/part-*.rds | 各批精确 R 对象 |
| manifest.rds | 完整状态、配置、输入和输出校验、版本、运行环境、时间及文件大小 |

CSV 是逗号分隔、双引号转义的文本，支持引号内换行。编码通过 encoding 显式选择
UTF-8、GB18030 或 latin1。无效编码、引号及字段数量会报错。数据行号按 CSV
记录计数。金额表头换算后的金额以元表示，summary 的 unit 保存源表头配置。

## 保存配置与命令行

```r
config_file <- tempfile(fileext = ".rds")
saveRDS(list(spec = spec, id_column = "id", chunk_size = 2L, encoding = "UTF-8"), config_file)
cn_stream_verify(output_dir, manifest)
```

将输入、自己保存的配置和输出目录路径代入命令。

```sh
Rscript docs/stream-cleaning-cli.R input.csv config.rds output-directory
Rscript docs/stream-cleaning-cli.R input.csv config.rds output-directory --resume
```

读取自己生成的配置、manifest 和分块 RDS。manifest 中的总记录数与 summary 的
字段数分开记录，三列、十万条记录对应三十万个待解析字段值。

分块 RDS 保留 R 数值及其属性。CSV 使用文本表示数值，重新读取时可能出现
浮点尾数差异。需要逐项精确比较时，使用分块 RDS 或 collect_cn_stream 的结果。

## 恢复约定

处理中间数据保存在 output-directory.work，完成后发布为 output-directory。
恢复会检查输入内容、配置、批次大小、包版本、工作流版本以及已完成分块的校验值。
首次续跑通过重扫输入定位到检查点，随后继续处理。完成后再次使用 resume=TRUE
会验证输出并返回原 manifest。检查点和 CSV 导出故障均可按这条流程重试。

运行时的 output-directory.lock 记录 PID 和主机。普通报错或 R 中断会释放锁。
进程被强制结束时，先核对 owner.txt，确认对应进程已结束后清理遗留锁，再恢复。
遇到输入或配置变化时，使用新的输出路径运行。完整来源与资源测量见
[阶段验收记录](stream-phase-validation-2026-11-15.md)。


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
