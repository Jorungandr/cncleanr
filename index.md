# cncleanr

中文表格里的金额、数量和区间，可以直接转成 R 数值。保留原文、上下界和每个失败单元格的位置，方便复核。

Parse compact Chinese numbers, quantities and ranges in R. Keep source text, interval boundaries and a review record for every failed cell.

## 从一列开始 · Quick start

```r
# install.packages("pak")
pak::pak("Jorungandr/cncleanr@v0.3.1")
library(cncleanr)

parse_cn_number(c("3万", "1.5亿", "15%"))
# 30000 150000000 0.15
```

## 按任务选择 · Find a workflow

| 数据与任务 | 教程 | 主要接口 |
| --- | --- | --- |
| 金额表头、错填单位、复核 | [财务报表 · Finance](articles/finance.html) | `clean_cn_table()` |
| 月薪区间、下限、面议 | [招聘薪资 · Recruitment](articles/recruitment.html) | `parse_cn_range()` |
| 百分数、缺失、质量门槛 | [统计报表 · Statistics](articles/statistics.html) | `cn_check()` |
| 逐批清洗、续跑、汇总 | [大文件 · Streaming](articles/streaming.html) | `clean_cn_csv_stream()` |

## 复核清洗结果 · Review failures

```r
d <- data.frame(id = c("001", "002"), amount = c("3万元", "待查"))
x <- clean_cn_table(d, "amount", id_column = "id")
x$review
cn_audit(x)$by_field
```

`success_rate` 以非缺失值为分母，`coverage` 以全部字段值为分母。两项指标衡量可解析性，原始数值的真实性需要结合业务核对。

Success rate uses nonmissing values. Coverage uses all field values. Both describe parsing outcomes.

[全部函数 · Function index](reference/index.html) · [性能复现 · Benchmarks](https://github.com/Jorungandr/cncleanr/blob/main/docs/table-workflows-validation.md) · [反馈问题 · Issues](https://github.com/Jorungandr/cncleanr/issues)
