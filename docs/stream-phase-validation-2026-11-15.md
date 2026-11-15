# 大文件清洗阶段验收 / Large-file workflow validation

## Milestone deliveries

| Milestone | Delivered result |
| --- | --- |
| Input/output contract | Comma-separated CSV, escaped quotes/multiline records, explicit encodings, record positions and per-field counts |
| Streaming execution | Logical-record batches, disk-backed RDS chunks, final streamed CSV publication and an opt-in collector |
| Field configuration | Parser/unit declarations, per-field missing markers, native/ratio/percent_points rules and source-unit metadata |
| Run/recovery records | Input identity, full normalized configuration, tool/package/runtime versions, byte sizes, checksums, timestamps and immutable checkpoints |
| Data/resource acceptance | Retained corpus, newly downloaded fields, independent expectations, scale measurements and fault injection |
| User delivery | Bilingual runnable guides, saved RDS job configuration, CLI, README entry and automated acceptance |

Entry points are `clean_cn_csv_stream()`, `collect_cn_stream()` and
`docs/stream-cleaning-cli.R`. The implementation reuses the extracted pure table
batch operation in `docs/table-cleaning.R` and the package's public parsers.

## Configuration and output contract

Configuration declares column, parser and monetary unit. Optional format and
missing-marker lists are normalized into the manifest. Ratio preserves numerical
fractions. Percentage-point conversion scales bare values once and retains
explicit percentages. Monetary/magnitude units in ratio fields and nonzero
conversion underflow produce explicit review records.

Fields count separately from records. Duplicate IDs retain each occurrence.
Review order is source record followed by field name. Scalar values, quantity
qualifiers, range bounds and inclusivity retain distinct columns. Generated-name
collisions are rejected before output work begins.

Input encodings are UTF-8, GB18030 and Latin-1, explicitly selected by the caller.
The reader supports quoted newlines, escaped quotes, UTF-8 BOMs and final records
without a terminal newline. Byte-block quote-balance validation precedes parsing.
Malformed structure/encoding causes an error.

## Checkpoints and failure recovery

Working data is stored in the designated `.work` directory. Each RDS batch has a
checksum receipt. A checkpoint becomes committed with a separately published
checksum marker. Resume validates the input/configuration/tool/package identity,
checkpoint and committed batches. It scans through already committed records
to locate a verified logical-record boundary.

CSV results are assembled from one RDS batch at a time. A completed manifest
records file checksums and byte counts before final directory publication.
Completed-run replay verifies files and returns the existing manifest.

Tests inject interruption after an uncommitted chunk, CSV write failure and final
directory-publication failure. Resume reproduces uninterrupted results. Tests
also reject changed inputs/configuration, concurrent input edits, corrupted
checkpoints and corrupted completed chunks. Failed chunk recovery regenerates
only the next uncommitted job-owned chunk.

The lock records its owner PID and host. Ordinary errors and R interrupts release
it. Forced termination can leave a stale lock requiring owner verification and
cleanup. The collector explicitly materializes all chunks in memory.

## Data validation

The retained business fixture contributes 6039 parser fields across financial,
salary, statistical and tourism contexts. Its other 308 entries represent
upstream business-review decisions. Independent expected values, qualifiers,
range endpoints, review positions and original identifiers are checked.

New downloads contribute 3462 numerical facts across four source groups.

| Source group | Source records | Numerical fields |
| --- | ---: | ---: |
| Ministry of Agriculture trade resource | 335 | 670 |
| Taipei monthly MRT statistics | 345 | 2760 |
| Open Prices price records | 20 | 20 |
| GitHub repository counters | 4 | 12 |

Government source values use independently constructed Decimal expectations.
Transport columns explicitly labelled 千元 are scaled by 1000. Other published
scales are retained. Price currency labels are preserved. Repository counters
are dated public metadata snapshots. An offline subset contains 192 fields
selected from these downloads and is exercised in CI.

Source attribution, licence declarations and snapshot hashes are recorded with
the fixtures.
[Government data](fixtures/stream-source-cases-README.md).
[Prices and counters](fixtures/stream-extra-sources-README.md).

Together, 9501 retained/new parser fields passed the streaming workflow locally.
Another format-specific check passed all 525 retained statistical percentage-point
fields. These are a subset of the retained corpus and are counted once above.
Synthetic tests independently check arithmetic, multiple failed columns, ratio
semantics, missing markers, all batch sizes, prefix-related column names, empty
inputs and all-success/missing/failure cases.

A separate million-record comparison passed exact equality between whole-input
and streaming results after canonical review ordering. It checks three million
field values, half a million review rows, and independent expected values.

## Resource methodology

Scale trials run in separate Windows R 4.6.1 processes with GCC 15.2. Each input
has three configured fields and repeated IDs. Amount strings are unique and use
hundred-yuan scaling. The other fields mix percentages, ranges, missing markers
and failures. At ten million records there are thirty million field values and
five million review rows.

Each size is a single complete run with 10000-record batches. Elapsed time
includes validation/hashing, reading, parsing, checkpoints, RDS and CSV output.
Process peak working set is sampled from the R worker's own PID using Windows
PeakWorkingSet64. R heap statistics are recorded separately. Temporary large
inputs/outputs are cleaned after measurement, while scripts, manifests and raw
cost records are retained under `outputs/stream-phase-2026-11-15/`.

Measurements use implementation commit `ec69563`. Stored manifests were checked
against the final tool-file hashes and independent record/field totals.

| Records | Field values | Elapsed seconds | Peak working set MiB | R heap high-water MiB |
| ---: | ---: | ---: | ---: | ---: |
| 100000 | 300000 | 1.69 | 113.98 | 71.4 |
| 1000000 | 3000000 | 32.57 | 159.50 | 116.8 |
| 10000000 | 30000000 | 325.48 | 158.20 | 113.6 |

Input sizes are 3.21, 33.03 and 339.88 MiB. Combined CSV/chunk-RDS output sizes
are approximately 0.0311, 0.3150 and 3.1916 GiB. These output sizes exclude small
checkpoint, receipt and job metadata. At ten million records the returned manifest
is about 0.206 MiB. Peak working set stays near 160 MiB from one to ten million
records for this workload. Arbitrarily long records can require more memory.

## User/API evaluation

The streaming entry, collector and normalized configuration are delivered as
repository tools with manifest schema 1. The installed-API candidate now has an
explicit contract and repeatable tests. A future package-level API release can
use these trial results together with a configuration/manifest migration plan.
The current guides provide direct R and command-line usage from a checkout.

The Chinese and English guide code is identical. The complete local documentation
audit executes sixty runnable R blocks when optional dependencies are available.
The installed-package audit also executes CLI installation-path and completed-run
replay checks. Source audits run across the existing five-platform CI matrix.

Implementation commit `ec69563c81e73b36e1c412d6bfdeb131f6e1d5ed` passed all
five jobs in [GitHub Actions run 43705084815](https://github.com/Jorungandr/cncleanr/actions/runs/43705084815).
Ubuntu R-release completed `R CMD check` with `Status: OK`, built the PDF manual
and passed 1832 package assertions. Both streaming guides ran their four literal
R blocks, and the installed-package CLI/replay audit passed.

## 中文记录

本阶段完成了流式读写、逐字段配置、运行记录、检查点续跑、命令行和双语教程。
已核对已有 6039 个解析字段与新采集的 3462 个数值字段。百万行、三百万字段的
整批与流式结果逐项一致。失败恢复覆盖未提交分块、CSV 写出和目录发布故障，
损坏输入、输入变化及输出校验失败会明确报错。

最终代码的十万、百万、千万行完整运行分别耗时 1.69、32.57、325.48 秒，
实际 R 工作进程峰值工作集分别为 113.98、159.50、158.20 MiB。
每行包含三个待解析字段，耗时包含校验、解析、检查点及文件输出。
以上为本机各一次测量。五个平台的 GitHub 检查全部通过，包测试通过 1832 项断言。

恢复时会重扫已提交记录来定位检查点。强制结束进程后，需要核对并清理遗留锁。
大文件可直接使用磁盘文件及 manifest 汇总，collect_cn_stream 会加载完整结果。
