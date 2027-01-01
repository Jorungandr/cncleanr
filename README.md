# cncleanr

[文档网站](https://jorungandr.github.io/cncleanr/) · [行业教程](https://jorungandr.github.io/cncleanr/articles/index.html)

[English](https://github.com/Jorungandr/cncleanr/blob/main/README_EN.md) | **中文**

[![R-CMD-check](https://github.com/Jorungandr/cncleanr/actions/workflows/R-CMD-check.yaml/badge.svg)](https://github.com/Jorungandr/cncleanr/actions/workflows/R-CMD-check.yaml)

`cncleanr` 用于安全解析中文表格、网页和统计公报中的紧凑数字、模糊数量及数值区间。

它不会只截取字符串中遇到的第一个数字。无法完整解释的非缺失值会变成 `NA`，同时产生警告并记录失败原因。

按任务选择函数可查看[函数与返回值](#返回值速查)。表格清洗从
[CSV 示例](docs/csv-cleaning.md)开始，带 K、计薪周期或“13薪”的字段使用
[薪资示例](docs/salary-adapter-guide.md)。
需要按列配置并一次输出清洗表、复核表和质量汇总时，使用
[完整 CSV 清洗示例](docs/table-cleaning-guide.md)。
百万级 CSV 的逐批读写、字段缺失配置及检查点续跑见
[大文件流式清洗](docs/stream-cleaning-guide.md)。

## 安装

### 正式版本

从 [CRAN](https://CRAN.R-project.org/package=cncleanr) 安装（2026-11-13 核对为 0.2.5）：

```r
install.packages("cncleanr")
```

下文示例以 GitHub v0.3.6 为基准。表头单位、`cn_subset()` 和 `cn_summary()`
分别从 0.2.6、0.2.13 和 0.2.19 开始提供，运行这些示例请安装 GitHub 版本：

```r
install.packages("pak")
pak::pak("Jorungandr/cncleanr@v0.3.6")
```

### 开发版本与源码安装

需要后续开发改动时，可以安装开发分支（`main` 会随开发变化；可将 `main` 换成完整提交 SHA 来固定代码）：

```r
install.packages("pak")
pak::pak("Jorungandr/cncleanr@main")
```

开发版仍是一个 R 包、一套 R 接口，内含注册的 C 数值和字符规范化函数。源码安装必须先准备编译工具；没有可用编译器时会安装失败，不会自动改装为纯 R 版本。

从 0.2.9 开始，规范化会明确拒绝非法 UTF-8（如截断字节序列），而不是继续处理损坏的文本。
这是编码错误，不是普通的数值解析失败；`strict = FALSE` 也会报错，不会产生可继续使用的部分结果。
请先按数据实际编码正确导入或转换；有效 UTF-8 和 Latin-1 文本的处理不变。
从 0.2.13 起，错误会指出 `x` 或 `na` 中首个失败值的原始位置，例如
``Input `x` at position 3``，而不是去重或回退后的内部位置。

- Windows：安装与 R 版本匹配的 [Rtools](https://cran.r-project.org/bin/windows/Rtools/)。
- macOS：准备 Xcode Command Line Tools 和与 R 兼容的 C 编译器，参见 [R 官方安装说明](https://cran.r-project.org/doc/manuals/r-release/R-admin.html#macOS)。
- Linux：准备 C 编译器、`make` 和 R 开发文件，参见 [R 官方源码包安装说明](https://cran.r-project.org/doc/manuals/r-release/R-admin.html#Installing-packages)。

本包自身没有 Fortran、OpenMP 或额外运行时 R 依赖。若安装适合系统和 R 版本的预编译二进制包，不需要本地编译本包；GitHub `main` 安装属于源码安装，不要假设有对应二进制包。

安装后重启 R 会话，再检查实际加载的版本和路径：

```r
library(cncleanr)
packageVersion("cncleanr")
find.package("cncleanr")
parse_cn_number(c("3万", "１２．５％"))
#> [1] 30000.000     0.125
```

需要复现时使用固定标签或记录安装的完整提交 SHA。

### 获取 CSV 和薪资示例

本页链接的最新教程和独立适配器位于 GitHub 仓库的 `docs/` 目录。
下载[完整 main 仓库](https://github.com/Jorungandr/cncleanr/archive/refs/heads/main.zip)，
解压后在含有 `DESCRIPTION` 的仓库根目录运行教程命令。
安装 cncleanr 后，另行获取这份仓库代码即可使用这些示例。

### 性能与发布记录

跨平台验收和更新摘要见[GitHub 发布与验收记录](docs/release-next.md)。

开发版性能记录：[C 数值加速](docs/native-optimization.md)、[限定词与字符标准化优化](docs/qualifier-optimization.md)、[混合批次优化](docs/mixed-optimization.md)、[格式化数值优化](docs/formatted-optimization.md)。计时随格式和重复率变化，不保证所有输入达到相同耗时。

开发版已将全角字符和特殊负号转换合并为共享 C 扫描，供数字、数量和区间解析复用；空白分组检查仍保留。本地百万条全角样本耗时由 0.99 秒降至 0.66 秒，详见上述格式化数值性能记录。

空白清理也已复用该 C 扫描；数字之间的空白仍先检查分组合法性，不会把 `1 2` 悄悄解析成 `12`。

本轮性能调优收尾记录见[性能总结](docs/performance-final.md)：涵盖十万条、百万条以及三种解析函数，保留完整错误诊断。后续维护以正确性、兼容性和实际问题为主，不承诺所有格式统一低于 0.1 秒。

0.2.14 修复五千位等超长有效数字配合抵消指数时的误拒绝，并保留舍入临界点的尾数方向。
补救仅用于超长、极端数值的回退路径，普通数值快速路径不变；见[修复与性能验证](docs/long-decimal.md)。

## 从导入到质量检查

用列名选择字段，编号等原始列会保留。下面两列分别按万元和区间解析。使用 `cn_mutate()` 可以在管道中追加结果，支持分组 tibble 和带键的 data.table。默认遇到失败会抛出带复核表的 `cn_parse_error`，设置 `strict = FALSE` 可保留状态列并汇总警告。

```r
library(cncleanr)
rules <- cn_spec(c("amount", "interval"), c("number", "range"), c("万元", ""))
sales <- data.frame(id = c("001", "002"), amount = c("3", "4万元"),
                    interval = c("3-5万", "小于3万"))
parsed <- cn_mutate(sales, rules)
stopifnot(identical(parsed$amount__value, c(30000, 40000)))
path <- tempfile(fileext = ".csv")
write.csv(sales, path, row.names = FALSE, fileEncoding = "UTF-8")
batch <- read_cn_table(path, rules, id_column = "id")
cn_check(batch, min_success = 0.99, min_coverage = 0.95)
stopifnot(identical(batch$cleaned$id, sales$id))
unlink(path)
```

`cn_check()` 会检查每一列，失败时可用 `tryCatch(cn_check(batch), cn_quality_error = function(e) e$fields)` 取得不达标的列。启用的指标缺少分母时会判为不达标。按列指定缺失值可用 `missing = list(amount = c("", "保密"))`，其余列沿用默认值。

Excel 需安装 readxl，使用 `read_cn_table("sales.xlsx", rules, sheet = 1)`。表头带百分号时，单元格存储为 0.15 用 `unit = ""`，存储为 15 用 `unit = "%"`。Excel 显示格式可能丢失，编号应在源文件中存成文本。`main` 分支中 `read_cn_table()` 还支持 `skip`（跳过前置说明行，正文仍执行完整引号与编码校验）、`range`（Excel 单元格范围）和 `n_max`（导入前抽样预览）。多文件/多工作表共用规则见[批量导入指南](docs/batch-import-workflow.md)，人工修订回填见[复核回填指南](docs/review-backfill-workflow.md)。文件入口整表载入内存，大文件见[流式教程](docs/stream-cleaning-guide.md)。

## 大文件流式清洗

安装 0.3.6 后可直接运行。只需统计时读取 `job$summary`。使用 `walk_cn_stream()` 逐批处理，`collect_cn_stream()` 会将全部结果放入内存。恢复任务时沿用原路径、包版本和配置，并设置 `resume = TRUE`。详见[断点恢复教程](https://jorungandr.github.io/cncleanr/articles/streaming.html)。

```r
library(cncleanr)
input <- tempfile(fileext = ".csv")
target <- tempfile()
writeLines(c("id,amount", "001,3", "002,4"), input)
job <- clean_cn_csv_stream(input, "amount", target, id_column = "id")
stopifnot(job$rows == 2, cn_stream_verify(target))
walk_cn_stream(target, function(batch, i) print(sum(batch$cleaned$amount__value)))
unlink(c(input, target), recursive = TRUE)
```

### 复用规则与检查质量

把格式和缺失标记写入同一个配置。整表、文件、管道、流式处理以及收集后的 `spec` 都能复用。百分数模式将 15 和 15% 都转成 0.15，比例模式保留裸数值。一个字段的缺失标记只指定一次。

```r
rules <- cn_spec(c("growth", "share"),
                 format = c("percent_points", "ratio"),
                 missing = list(growth = "withheld"))
d <- data.frame(growth = c("15", "withheld"), share = c("0.3", "25%"))
x <- clean_cn_table(d, rules)
cn_check(x, min_success = 1, min_coverage = c(.default = 1, growth = .5))
stopifnot(identical(x$cleaned$growth__value, c(.15, NA)),
          identical(clean_cn_table(d, x$spec), x))
```

`cn_check(job)` 直接检查完成任务的汇总。用 `cn_stream_verify(target, deep = TRUE)` 逐批检查全局行号和计数。设置 `compress = TRUE` 压缩分块，续跑时保持相同设置。CSV、TSV 中的非法引号和字段数量将触发包含记录号、字段号的错误，表头为第 1 条逻辑记录。旧版用过不规范引号的文件建议从原始文件重新导入。

## 清洗数据框

指定列名即可识别末尾圆括号或方括号中的金额单位和百分号，支持全角括号。未知标签按无表头单位处理。百分比列中，裸数 15 和 15% 都得到 0.15。若原始数值已是比例，请在配置中指定 `unit = ""` 关闭识别。显式单位优先。金额单位冲突的单元格进入复核表。

```r
library(cncleanr)
d <- data.frame("收入（万元）" = c("3", "4万元", "2亿元"),
                "增长率（%）" = c("15", "15%", "暂无"), check.names = FALSE)
out <- clean_cn_table(d, names(d))
out$cleaned
out$review
out$summary
stopifnot(identical(out$cleaned[["收入（万元）__value"]], c(30000, 40000, NA)))
```

### 数据质量报告

`success_rate` 是成功解析数占非缺失值的比例，`coverage` 是成功解析数占全部字段值的比例。分母为零时返回 NA。同一行两列失败计为两次失败、一条待复核记录。`top` 只限制每列高频异常值的展示数量，完整明细可用 `write.csv(report$review, "review.csv", row.names = FALSE)` 导出。

```r
report <- cn_audit(out, top = 5)
report$overall
report$by_field
report$reasons
report$frequent
stopifnot(report$overall$failed == 1, report$overall$success_rate == 4/5)
```

## 企业营收清洗示例

本轮修复与检查记录见[系统整改](docs/systematic-hardening.md)，公开数据复现见[快照与审计入口](docs/data-audit-reproduction.md)。

完整案例：[真实财报清洗：表头单位、混合指标与异常定位](docs/financial-table-example.md)。

公开数据案例：[将缺失值、错误标记与长文本分开处理](docs/open-data-cleaning.md)。

CSV 工作流：[保留原文与编号、按列处理单位、导出异常清单](docs/csv-cleaning.md)。

进阶流程：[分批合并、连续筛选排序与 CSV 诊断保存](docs/cleaning-workflows.md)。
这些示例与测试随 0.2.14 一并提供，不改变分批合并及诊断保存的既有规则。
仓库 `main` 另提供[逐批累计汇总示例](docs/cleaning-workflows.md#只保留分批汇总不保留各批解析结果)，
复用 `cn_summary()`，不保留各批解析对象；新增累计流程从 v0.2.20 起收录，旧附件不变。
CSV 是交换格式，不保证 double 逐位往返，也不保存 R 诊断属性；无损保存请用
RDS，详见上述 CSV 指南。仓库 CI 另直接执行中英文 README 的 R 示例，安装命令
不执行；可选 `units` 示例只有在依赖可用时才运行，并明确报告未运行的部分。

下面的流程保留原始文本，解析营收列，并把无法解析的记录定位回原始企业：

```r
library(cncleanr)

enterprises <- data.frame(
  company = paste0(c("甲", "乙", "丙", "丁", "戊"), "公司"),
  revenue_raw = c("3.2亿元", "约5万", "10万+", "暂无", "3万abc")
)

parsed <- suppressWarnings(parse_cn_quantity(enterprises$revenue_raw))
cleaned <- cbind(enterprises, parsed)
cleaned
#>   company revenue_raw   value qualifier
#> 1 甲公司     3.2亿元 3.2e+08      exact
#> 2 乙公司       约5万 5.0e+04     approx
#> 3 丙公司       10万+ 1.0e+05   at_least
#> 4 丁公司        暂无      NA       <NA>
#> 5 戊公司      3万abc      NA       <NA>

problems <- cn_problems(parsed)
problem_rows <- cbind(
  company = enterprises$company[problems$index],
  problems
)
problem_rows
#>   company index  value                                      reason
#> 1 戊公司      5 3万abc value does not match the supported number syntax

write.csv(
  cleaned,
  "enterprise_revenue_cleaned.csv",
  row.names = FALSE,
  fileEncoding = "UTF-8"
)
```

这里使用 `suppressWarnings()`，是因为下一步会通过 `cn_problems()` 检查完整的结构化问题；如果不准备检查问题，不建议隐藏警告。

## 精确数字

```r
library(cncleanr)

parse_cn_number(c("1.25万", "￥3亿元", "12.5%", "１．２e５", "暂无"))
#> [1] 1.25e+04 3.00e+08 1.25e-01 1.20e+05       NA
```

支持的常见形式包括：

- `万`、`亿`、`万亿`，以及金额单位 `千元`（如 `1.5千元` 为 `1500`）；
- `元`、`人民币`、`￥`、`¥`、`RMB`、`CNY`、`块`和`块钱`；
- 百分数和科学计数法；
- 全角数字、标点、指数，以及 PDF 常见的异体负号；
- 普通空格、不间断空格、窄空格和全角空格组成的合法三位分组；
- 普通负数和会计括号负数；
- 可配置的缺失值标记。

数字间的空格只在构成合法三位分组时才会被接受：`1 234` 会解析为 `1234`，但 `1 2` 和 `12 34` 会报告错误，不会被静默拼接。

### 明确的复合数量

从 GitHub 0.2.20 起，支持两项或三项带完整单位的 `万亿／亿／万` 组合，单位必须
严格递减、不重复。各项允许非负小数和合法逗号分组；正负号、货币标记和财务括号
只作用于整格表达：

```r
parse_cn_number(c("1亿2000万", "1万亿2亿3万", "-￥1亿2000万元"))
# Values: 120000000; 1000200030000; -120000000
parse_cn_quantity("约1亿2000万")$value
#> [1] 1.2e+08
parse_cn_range("1亿2000万-2亿")$upper
#> [1] 2e+08
```

`3万5`、`3万5000元`、`1万2亿`、`1亿2亿`、项内货币标记、项内科学计数法、
数字间空格分组和百分比不属于复合语法；原有单项分组与科学计数法仍支持。
复合数量与任何 `unit=` 表头单位冲突；含复合端点的区间，两端都需显式尾单位，
因此 `1-2亿3000万` 不会被猜成左端为 1 万。分项及总和必须有限；使用 double
求和，不保证十进制金额的任意精度。

## 表头单位

表头注明“单位：千元”，单元格却只有数字时，可显式传入 `unit`：

```r
parse_cn_number(c("123.5", "1.5千元", "暂无"), unit = "千元")
#> [1] 123500   1500     NA
```

支持 `元`、`百元`、`千元`、`万`、`万元`、`亿`、`亿元`、`万亿`、`万亿元`。

GitHub 0.2.21 新增百元适配，沿用千元规则：

```r
parse_cn_number("3百元")                 # 300
parse_cn_number(c("3", "3百元"), unit = "百元") # 300 300
parse_cn_quantity("约3百元")$value       # 300
parse_cn_range("3-5百元")$upper          # 500
```

仅支持完整金额单位 `百元`，不将裸 `百` 或 `百块` 当作单位。

从 0.2.22 起，数量与区间函数也接受 `unit` 表头单位（默认 `NULL`，不换算）：

```r
parse_cn_quantity("约3", unit = "百元")$value   # 300
parse_cn_range("3-5", unit = "千元")$upper     # 5000
parse_cn_range("3-5千元", unit = "千元")$upper # 5000
```

明确写出的单位必须与表头倍数一致，不重复换算；百分比与表头单位冲突。
指定 `unit` 时，数值型输入中的无穷值或溢出会报告问题，缺失值仍为缺失；
文字上下界产生的开放端点（如“大于3”的上限 `Inf`）不受影响。

从 0.2.23 起，区间失败诊断会保留单位冲突、溢出等具体原因；当拆分候选唯一时，
会标注 `left range endpoint` 或 `right range endpoint`。可解析值和诊断表结构不变，
但 `reason` 文本及 `cn_summary()` 的原因分组可能更具体；不要依赖旧的笼统原因文本。
缺失端点、多种拆分候选和数字分组错误仍采用保守诊断，不猜测原因。

0.2.24 统一了括号负数的共享单位规则：`(3万)-5万` 与 `(3)-5万` 都表示
`-30000` 到 `50000`。请注意，`(3万)-5` 现在也按共享单位解释为这一范围，
不再把上界当作 `5`。已有明确单位不重复添加，复合数量仍不猜测共享单位。
解析输入及 `na` 必须是无维度向量；矩阵或数组需先显式选择一列。
`cn_summary()` 也会拒绝倒置边界、非法限定词和不一致的缺失/端点标志，
但不能由普通 R 对象证明诊断来源，仍应在修改结果前汇总。
没有单位的值按表头换算；已有相同倍率的单位只换算一次（`万` 和 `万元`
视为同倍率）。不同倍率的显式单位、百分比会报告问题，不会自动覆盖。
不传 `unit` 时行为不变。传入 `unit` 时，数值型输入也进行换算，
`NA`/`NaN` 作为缺失值，`Inf`、`-Inf` 和换算溢出报告问题。
从 0.2.15 起，带类的数值输入也先调用 `as.double()`（包括适用的 S3 方法），
再按转换后的数值判断缺失和换算，保留原始名称；见[转换一致性验收](docs/numeric-conversion.md)。
`unit` 可用于三个解析函数，表头单位由调用方明确传入。
仅对适用的金额行或列传入表头单位；同表中的每股收益（元/股）、
人数或比率可能有自己的单位，不能整表统一乘以金额倍率。

## 导入类型与单位安全

从 0.2.18 起，数值转换方法必须返回与输入等长、无类别和维度的 double 向量，
否则明确报错，避免行数变化或字符串被误当数值。合法方法的警告仍正常传出。

从 0.2.17 起，三个解析接口都尊重 `haven_labelled_spss` 的 `na_values`／
`na_range`：例如定义为缺失的 97、99 不会再变成真实数值，字符型特殊缺失也不再
误列为解析错误。普通标签仍按原始编码处理，不把标签文字当数字；不传表头单位时
保留既有 NA／NaN／带标签 NA，表头换算仍按现有规则统一输出缺失值。

直接传入 `units` 对象现在会报错（包括空向量、无量纲单位），而不是静默丢弃单位。
请先明确转换到所需单位，再显式移除单位，例如：

```r
x <- units::set_units(c(1000, 2000), "m")
x <- units::set_units(x, "km")
parse_cn_number(units::drop_units(x))
#> [1] 1 2
```

这不是自动单位识别或金额转换。上述第三方包不是本包运行时依赖。
integer64 转 double 的精度警告仍会传出，不能保证大整数或金额的十进制精确性。
详细范围及复现见[导入类型验收](docs/import-types.md)。

## 模糊数量与不等式

GitHub 0.2.7 允许一个约数前缀搭配“左右”：`约15%左右` 返回
`value = 0.15`、`qualifier = "approx"`。混合不等式、重复前缀或后缀
仍报告问题；约数不自动转换为确定区间。此改动不在 0.2.6 中。

`parse_cn_quantity()` 保留原文中的约数与模糊限定含义。

```r
parse_cn_quantity(c("3万", "约3万", "超过2亿", "不少于5万", "10%以下"))
#>     value    qualifier
#> 1   3e+04        exact
#> 2   3e+04       approx
#> 3   2e+08 greater_than
#> 4   5e+04     at_least
#> 5   1e-01      at_most
```

六种 `qualifier` 的含义和边界如下：

| `qualifier` | 含义 | 边界语义 |
| --- | --- | --- |
| `exact` | 精确值 | 等于 `value` |
| `approx` | 约数 | 以 `value` 为近似值，不定义开闭边界 |
| `greater_than` | 大于 | `> value`，不包含边界 |
| `at_least` | 不小于 | `>= value`，包含边界 |
| `less_than` | 小于 | `< value`，不包含边界 |
| `at_most` | 不大于 | `<= value`，包含边界 |

常见不等式表达具有明确的边界含义：

- `大于3万`、`小于3万`：不包含边界；
- `超3万` 按“大于3万”处理，不包含边界；
- `不大于3万`、`不小于3万`：包含边界；
- `<`、`>`、`<=`、`>=`、`≤`、`≥` 及其全角形式也可以使用；
- `10万+` 按“不少于10万”处理；
- `50余`、`10万余`、`50余万` 和 `50余万元` 均保留“大于”的限定含义。

## 数值区间

`parse_cn_range()` 返回上下界以及边界是否包含在区间内。

```r
parse_cn_range(c("3万-5万", "3-5万", "10万元以上", "低于2亿"))
#>   lower upper lower_inclusive upper_inclusive
#> 1 3e+04 5e+04            TRUE            TRUE
#> 2 3e+04 5e+04            TRUE            TRUE
#> 3 1e+05   Inf            TRUE           FALSE
#> 4  -Inf 2e+08           FALSE           FALSE
```

`3-5万` 这类共享单位会自动应用到数据区间的两个端点；`3-5千元` 为 `3000` 到 `5000`。上下界颠倒或端点无法解析时会报告问题。
科学计数法中的符号不会被误认为区间分隔符，因此 `1e-3` 和 `1e-3-2e-3` 都可以正确解析。

从 0.2.10 开始，区间中的三位空格分组按两个端点分别校验：
`1 234-2 345` 返回 `1234` 到 `2345`，`1 234-2 345万元` 返回
`12340000` 到 `23450000`。`1 23-2 345` 仍报告非法分组，不会直接删除
空格拼接数字；`2 345-1 234` 报告上下界颠倒。单个约数不能替代确定区间。

从 0.2.11 开始，文本端点的缺失标记在补共享单位前后都检查。
设置 `na = "0"` 时，`0-5万` 会因缺失端点报告问题，不会把 `0` 补成
`0万` 后恢复成有效值；`strict = TRUE` 会报错。标记按规范化文本匹配，
不是数值相等比较，因此 `0万-5万` 不匹配标记 `"0"`。若整个单元格本身
匹配 `na`，仍按普通缺失值处理，不产生解析问题。

## 返回值速查

所有解析函数都保持输入顺序，每条输入对应一条结果；问题信息可以从结果对象中单独取出。

| 函数 | 返回值 |
| --- | --- |
| `parse_cn_number()` | 数值向量，每条输入对应一个值 |
| `parse_cn_quantity()` | 含 `value` 和 `qualifier` 两列的数据框 |
| `parse_cn_range()` | 含 `lower`、`upper`、`lower_inclusive` 和 `upper_inclusive` 四列的数据框 |
| `cn_problems()` | 含 `index`、`value` 和 `reason` 三列的数据框；没有问题时返回零行 |
| `clean_cn_csv_stream()` | 流式清洗 CSV，支持断点恢复 |
| `cn_stream_verify()` | 校验完整输出目录 |
| `walk_cn_stream()` | 按批次访问结果，控制内存开销 |
| `collect_cn_stream()` | 将完整结果加载到内存 |
| `cn_spec()` | 构建可复用的列配置 |
| `cn_mutate()` | 在数据框管道中追加解析列 |
| `read_cn_table()` | 导入并清洗 CSV、TSV、XLS 或 XLSX |
| `cn_check()` | 逐列检查解析成功率和覆盖率 |
| `cn_audit()` | 汇总清洗质量，按失败原因和各列高频异常值排序 |
| `clean_cn_table()` | 清洗指定列，返回原表、解析结果、复核记录、汇总和配置 |
| `cn_subset()` | 筛选、重排或重复取行后的解析结果，同时更新问题行号 |
| `cn_summary()` | 含 `counts` 和 `reasons` 两张表的列表，分别汇总解析状态及失败原因 |

数值型输入会直接转换为双精度数值并保留，包括 `Inf`、`-Inf` 和 `NaN`。
`parse_cn_quantity()` 将有限数值及 `Inf`、`-Inf` 标记为 `exact`，而
`NA`、`NaN` 的限定词为缺失。`parse_cn_range()` 将非缺失数值表示为包含
该值的点区间；由文本不等式生成的无穷边界表示开放区间，与数值型
`Inf`、`-Inf` 点输入不同。

## 查看解析问题

```r
result <- suppressWarnings(parse_cn_number(c("2万", "约3万", "abc")))
cn_problems(result)
#>   index value                                      reason
#> 1     2  约3万 value does not match the supported number syntax
#> 2     3   abc value does not match the supported number syntax
```

### 汇总清洗质量

从 GitHub 0.2.19 起，`cn_summary()` 返回普通列表中的两张表，不重新解析原文：

```r
parsed <- suppressWarnings(parse_cn_number(c("3万", "bad", "暂无", NA)))
report <- cn_summary(parsed)
report$counts
#>   total parsed missing failed
#> 1     4      1       2      1
report$reasons
#>                                                reason count
#> 1 value does not match the supported number syntax     1
```

`counts` 的成功、缺失、失败之和等于总条数；`reasons` 按失败原因首次出现顺序计数。
数量和区间结果也可直接传入，成功数量包括有效限定词和开放边界；数值型 `Inf`／
`-Inf` 算成功，`NA`／`NaN` 没有失败诊断时算缺失。重复筛选的行会重复计数。
请在普通筛选、修改、合并或 CSV 导出前汇总，或传入 `cn_subset()` 的结果。
明显损坏的诊断会报错，但已丢失的诊断不能自动恢复，也无法保证识别任意修改。
只有显式调用汇总函数才扫描结果，不增加原解析函数的处理耗时。

普通模式会把失败位置返回为 `NA`，保留其他可用结果，同时发出警告。清洗流程如果要求“任意一行失败就停止”，可以设置 `strict = TRUE`：

```r
parse_cn_number(c("2万", "abc"), strict = TRUE)
```

无论使用哪种模式，自定义缺失值（例如默认支持的 `"暂无"`）都不算解析失败。

### 筛选和排序时保留诊断

从 0.2.13 起，使用 `cn_subset()` 显式筛选、重排或重复取行；数字向量和数据框的返回类型不变：

```r
parsed <- suppressWarnings(parse_cn_number(c("bad", "2万", "wrong", "1万")))
rows <- c(3L, 2L, 1L, 3L)
selected <- cn_subset(parsed, rows)
cn_problems(selected)$index
#> [1] 1 3 4
cn_problems(selected)$value
#> [1] "wrong" "bad" "wrong"
clean <- cn_subset(parsed, !is.na(parsed))
sorted <- cn_subset(parsed, order(parsed, na.last = TRUE))
```

问题行号始终对应当前结果的位置；如需原始编号，保留 `rows` 并通过
`rows[cn_problems(selected)$index]` 映射回原输入。重复取行会重复对应的问题记录。
从 0.2.16 起，带类的数值下标先用 `as.double()` 转换一次再校验和筛选，
包括 integer64 下标；原始编号请随实际选择同步维护。见[系统检查记录](docs/system-audit.md)。
逻辑筛选必须与输入等长；数值索引支持整数、零和负索引，不接受缺失、非整数或越界值。
普通 `[]`、修改、合并结果仍不自动维护诊断；请先使用此函数，它不能修复已经丢失或过期的属性。
可运行示例和验证记录见[诊断工作流](docs/diagnostic-workflow.md)。

## 常见失败原因

`cn_problems()` 的 `reason` 可以直接用于定位以下问题：

| 情况 | 示例 | `reason` |
| --- | --- | --- |
| 不支持的语法 | `3万abc` | `value does not match the supported number syntax` |
| 数字空格分组无效 | `1 2` | `digits use invalid whitespace grouping` |
| 限定词重复或冲突 | `超过3万左右` | `multiple or conflicting qualifiers` |
| 区间上下界颠倒 | `5万-3万` | `range lower bound is greater than its upper bound` |
| 区间端点无效 | `3万-abc` | `right range endpoint: value does not match the supported number syntax` |
| 数值超出有限双精度范围 | `1e308万` | `value is outside the finite double range` |

遇到失败时，先在普通模式下调用解析函数并查看 `cn_problems()`；只有在清洗流程要求“任意一行失败就停止”时，才使用 `strict = TRUE`。

## 开发与测试

项目包含两套测试：

- `tests/parser.R`：无额外依赖的基础包检查；
- `tests/testthat/`：覆盖边界条件和错误行为的完整开发测试。

每次推送都会在 Linux、macOS 和 Windows 上运行 GitHub Actions 检查。
Ubuntu R-release 还会独立安装当前源码，并运行扩大一致性检查及 haven、units、
bit64 导入类型检查；这些依赖仅用于 CI，不是包的运行时依赖。
扩大检查还覆盖表头单位、自定义缺失标记与重复／乱序分块同时使用的情况，
核对原始行号、严格模式、限定词、区间边界及汇总数量。
从导入到复核、导出的完整示例见[真实业务流程教程](docs/business-workflows.md)，
涵盖财报片段、不同计薪方式和统计字段；小型来源案例会在 CI 离线运行。
中英文财报教程和业务教程的 R 代码块也会在五个平台按原文执行，
财报示例的 CSV 导出会核对原文、单位和问题源行号。
薪资中的 K、计薪周期和“13薪”可参考[独立薪资示例适配器](docs/salary-adapter-guide.md)。
它显式返回结果与复核表，不改变包函数，不自动折算年收入。
薪资示例中裸加号结尾的金额会进入复核；明确“以上”的下限表达仍可解析。

Windows 本地开发若在 R 退出时遇到 `cli` 引发的崩溃，可使用
[`docs/run-r.ps1`](docs/run-r.ps1) 启动 R：它仅在缺失时补齐架构环境变量，
不修改全局环境，并保留真实退出码。详情见[环境诊断](docs/environment-diagnosis.md)。

## 设计边界

结果使用双精度浮点数，不是任意精度整数或十进制金额；超过 `2^53` 的整数可能舍入。
从 0.2.12 起，`1e309%`、`1e-330万亿` 等先换算后可表示的值会保留；最终仍舍入为零的非零文本报告下溢，不再静默返回零。
小数部分不支持空格分组，`.1 234` 和 `0.1 234` 都会被拒绝。
百分比与金额/数量不能混成区间，例如 `3%-5元`；`3-5%` 和 `3万-5亿` 仍然有效。
区间候选分隔符超过八个时明确拒绝，以限制异常文本的资源消耗。

筛选或排序时用 `cn_subset()`；若使用普通 `[]` 或合并、修改结果，请事先提取 `cn_problems()`，这些操作不会自动维护诊断属性。
缺失标记按文本匹配，不按数值相等匹配；限定数量仍匹配整格文本。矩阵/数组会被拒绝，须显式传入目标列。
单项会计括号区间支持双向共享单位，例如 `(3万)-5` 表示 −30000 到 50000；无效 UTF-8 会中断整批解析。

当前 CI 覆盖 Linux 的 R release/devel/oldrel-1，以及 Windows/macOS 的 R release；并未验证每个旧 R 版本、区域设置或硬件架构。

`cncleanr` 专注于实际数据源中的阿拉伯数字加中文单位，例如 `3.2亿元`、`约5万` 和 `3万-5万`。中文文字数字（例如“一万三千”）暂不属于本包的核心范围。

## 许可证

MIT
