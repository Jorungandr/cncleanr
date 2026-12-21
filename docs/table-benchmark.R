# Rscript docs/table-benchmark.R <installed-library> <new-result.rds>
args <- commandArgs(TRUE)
stopifnot(length(args) == 2L, dir.exists(args[1]), !file.exists(args[2]))
library(cncleanr, lib.loc = normalizePath(args[1], mustWork = TRUE))
cat(R.version.string, "cncleanr", as.character(packageVersion("cncleanr")), "\n")
for (n in c(100000L, 1000000L)) {
  d <- data.frame(amount = as.character(seq_len(n)),
                  rate = rep(c("20%", "15", "bad", NA), n / 4),
                  estimate = rep(c("约3万", "5万+", NA, "bad"), n / 4))
  spec <- data.frame(column = names(d), parser = c("number", "number", "quantity"),
                     unit = c("万元", "%", ""))
  for (i in 1:3) {
    gc()
    elapsed <- system.time(x <- clean_cn_table(d, spec))[3]
    audit <- system.time(a <- cn_audit(x))[3]
    stopifnot(a$overall$failed == n / 2, a$overall$parsed == n * 2,
              all(x$cleaned$amount__value == seq_len(n) * 1e4))
    cat(n, i, elapsed, audit, "\n")
    if (n == 100000 && i == 1) saveRDS(x, args[2])
    rm(x, a)
  }
}
