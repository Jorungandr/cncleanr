# Rscript docs/stream-benchmark.R <library> <rows> <repetitions> <output.csv>
# Use a fresh process for each package version and scale.
args <- commandArgs(TRUE)
stopifnot(length(args) == 4L, !file.exists(args[4L]))
library(cncleanr, lib.loc = normalizePath(args[1L], mustWork = TRUE))
size <- as.integer(args[2L])
runs <- as.integer(args[3L])
stopifnot(size >= 1L, runs >= 1L)
version <- as.character(packageVersion("cncleanr", lib.loc = args[1L]))
measure <- function(compress, iteration) {
  root <- tempfile("cn-stream-benchmark-")
  dir.create(root)
  on.exit(unlink(root, recursive = TRUE))
  path <- file.path(root, "sales.csv")
  target <- file.path(root, "result")
  for (start in seq.int(1, size, by = 10000)) {
    rows <- seq.int(start, min(size, start + 9999))
    d <- data.frame(id = sprintf("%06d", (rows - 1) %% 10000 + 1),
      amount = as.character(rows),
      share = rep(c("15", "15%", "bad", "暂无"), length.out = length(rows)),
      interval = rep(c("3-5万", "大于3万", "bad", "暂无"), length.out = length(rows)))
    write.table(d, path, sep = ",", qmethod = "double", row.names = FALSE,
                col.names = start == 1, append = start != 1, fileEncoding = "UTF-8")
  }
  spec <- cn_spec(c("amount","share","interval"), c("number","number","range"),
                  c("百元","",""))
  spec$format <- c("native", "percent_points", "native")
  options <- list(input = path, spec = spec, id_column = "id", output_dir = target)
  if (compress) options$compress <- TRUE
  gc(reset = TRUE)
  elapsed <- system.time(job <- do.call(clean_cn_csv_stream, options))[["elapsed"]]
  heap <- sum(gc()[,6L])
  stopifnot(job$rows == size, sum(job$summary$total) == 3 * size,
            sum(job$summary$failed) == 2 * floor((size + 1) / 4))
  amount <- 0
  walk <- system.time(walk_cn_stream(target, function(batch, i) {
    amount <<- amount + sum(batch$cleaned$amount__value)
  }))[["elapsed"]]
  stopifnot(amount == as.double(size) * (size + 1) * 50)
  data.frame(version, size, iteration, compress, elapsed, walk, heap_MiB = heap,
             output_MiB = sum(job$files$bytes) / 2^20)
}
modes <- if ("compress" %in% names(formals(clean_cn_csv_stream))) c(FALSE, TRUE) else FALSE
for (i in seq_len(runs)) for (compress in modes) {
  value <- measure(compress, i)
  print(value)
  first <- !file.exists(args[4L])
  write.table(value, args[4L], sep = ",", row.names = FALSE, col.names = first, append = !first)
}
