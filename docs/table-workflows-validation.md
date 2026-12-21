# Data-frame workflows in cncleanr 0.3.0

## Reproducing the comparison

Install each revision into a separate library. From the checkout root, run
the following commands with those library paths and unused output paths.

```sh
Rscript docs/table-benchmark.R old-library baseline.rds
Rscript docs/table-benchmark.R new-library candidate.rds
Rscript -e 'stopifnot(identical(readRDS("baseline.rds"), readRDS("candidate.rds")))'
```

Windows R 4.6.1 measurements use the same existing native library for both
installations. The native parser source was unchanged. Inputs contain three
fields per row, unique amount strings, repeated percentages, qualified values,
missing entries and failures. Each timing measures an in-memory operation.
Import and export time are separate. The first 100,000-row result from each
revision matched exactly, including the diagnostics and resolved configuration.

| Rows | Operation | 0.2.27 seconds, three runs | 0.3.0 seconds, three runs |
| ---: | --- | --- | --- |
| 100,000 | Clean | 0.49 / 0.50 / 0.47 | 0.30 / 0.33 / 0.28 |
| 100,000 | Audit | 0.03 / 0.03 / 0.03 | 0.03 / 0.03 / 0.03 |
| 1,000,000 | Clean | 5.14 / 5.28 / 5.77 | 3.42 / 3.25 / 3.30 |
| 1,000,000 | Audit | 0.25 / 0.24 / 0.25 | 0.21 / 0.21 / 0.22 |

The million-row cleaning median decreased by 37.5% on this input. Repeated
percentage tokens benefit from classifying distinct texts once. Workloads with
mostly unique texts can have different costs.

## Integration checks

Run `Rscript docs/ecosystem-audit.R installed-library optional-library` with
the optional packages named at the top of the script. It checks group metadata,
data.table keys and copy isolation, identifiers through readr, both Excel
formats against the R mtcars data, labelled SPSS missing values, and explicit
rejection of unit-bearing and integer64 inputs. The extended Ubuntu job runs
these checks against an independently installed package.

The streaming audit also checked 9,501 source-derived fields using the retained
local snapshots described in the [large-file report](stream-phase-validation-2026-11-15.md).
The offline fixture subset runs in CI.

## Scope

Quality rates measure how many values the parser could interpret. They cannot
establish whether a source value was factually correct. For Excel sheets with
percent labels, check the stored values before choosing a scale. The file
reader and the pipeline helper materialize their results. For bounded-memory
CSV processing use the [streaming workflow](stream-cleaning-guide_EN.md).
