# Run against a separate installation, with optional packages available.
args <- commandArgs(TRUE)
.libPaths(c(args, .libPaths()))
library(cncleanr)
for (pkg in c("dplyr", "tibble", "data.table", "readr", "readxl", "haven", "bit64", "units")) {
  stopifnot(requireNamespace(pkg, quietly = TRUE))
  cat(pkg, as.character(packageVersion(pkg)), "\n")
}
spec <- cn_spec(c("amount", "estimate", "interval"), c("number", "quantity", "range"),
                c("万元", "", ""))
d <- data.frame(id = c("001", "002", "003"), group = c("a", "a", "b"),
                amount = c("3", "4万元", NA), estimate = c("约3万", "50余", NA),
                interval = c("3-5万", "小于3万", NA))
reference <- cn_mutate(d, spec)
stopifnot(identical(reference$amount__value, c(30000,40000,NA)),
          identical(reference$interval__upper, c(50000,30000,NA)))
t <- tibble::as_tibble(d)
grouped <- dplyr::group_by(t, group)
result <- cn_mutate(grouped, spec)
stopifnot(identical(dplyr::group_vars(result), "group"),
          identical(as.data.frame(result), reference),
          identical(names(grouped), names(d)))
stopifnot(identical(dplyr::pull(dplyr::filter(result, !is.na(amount__value)), id), c("001", "002")))
dt <- data.table::as.data.table(d)
data.table::setkeyv(dt, "id")
original <- data.table::copy(dt)
out <- cn_mutate(dt, spec)
stopifnot(data.table::is.data.table(out), identical(data.table::key(out), "id"),
          identical(dt, original), identical(as.data.frame(out), reference))
data.table::set(out, i = 1L, j = "amount", value = "changed")
stopifnot(identical(dt, original))
csv <- tempfile(fileext = ".csv")
readr::write_csv(d, csv, na = "")
from_readr <- readr::read_csv(csv, col_types = readr::cols(.default = "c"), show_col_types = FALSE)
stopifnot(identical(cn_mutate(from_readr, spec)$amount__value, reference$amount__value),
          identical(read_cn_table(csv, spec)$cleaned$amount__value, reference$amount__value))
unlink(csv)
for (ext in c("xls", "xlsx")) {
  path <- readxl::readxl_example(paste0("datasets.", ext))
  mtcars <- read_cn_table(path, "mpg", sheet = "mtcars")
  stopifnot(nrow(mtcars$cleaned) == 32L,
            isTRUE(all.equal(mtcars$cleaned$mpg__value, datasets::mtcars$mpg)))
}
labelled <- data.frame(x = haven::labelled_spss(c(2, 97, NA), na_values = 97))
clean <- clean_cn_table(labelled, cn_spec("x", unit = "万元"))
stopifnot(identical(clean$cleaned$x__value, c(20000,NA,NA)),
          identical(clean$cleaned$x, labelled$x), cn_audit(clean)$overall$missing == 2)
for (column in list(bit64::as.integer64("9007199254740993"), units::set_units(1, m))) {
  stopifnot(inherits(try(clean_cn_table(data.frame(x = column), "x"), silent = TRUE), "try-error"))
}
cat("PASS: grouped tibble, keyed data.table, readr, Excel, SPSS and protected types\n")
