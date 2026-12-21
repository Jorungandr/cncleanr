test_that("malformed quotes cannot silently join digits", {
  path <- tempfile(fileext = ".csv")
  out <- tempfile()
  on.exit(unlink(c(path, out), recursive = TRUE))
  for (bad in c('1"2"3', '"42"3', '"abc', '""x')) {
    writeLines(c("id,x", paste0("001,",bad)), path)
    expect_error(read_cn_table(path, "x"), "record 2.*field 2")
    expect_error(clean_cn_csv_stream(path, "x", out), "record 2.*field 2")
    expect_false(dir.exists(out))
  }
})

test_that("configuration survives collection and callbacks use global rows", {
  path <- tempfile(fileext = ".csv")
  out <- tempfile()
  on.exit(unlink(c(path, out), recursive = TRUE))
  raw <- data.frame(x = c("15", "skip", "bad"), y = c("1", "2", "3"))
  write.csv(raw, path, row.names = FALSE)
  spec <- cn_spec(names(raw), format = c("percent_points","ratio"),
                  missing = list(x = "skip"))
  job <- clean_cn_csv_stream(path, spec, out, chunk_size = 1)
  result <- collect_cn_stream(out)
  expect_identical(result$cleaned$x__value, c(.15, NA, NA))
  expect_identical(clean_cn_table(raw, result$spec)$cleaned, result$cleaned)
  expect_identical(suppressWarnings(cn_mutate(raw, spec, strict = FALSE))$x__value, c(.15,NA,NA))
  walk_cn_stream(out, function(batch,i) {
    expect_equal(cn_audit(batch)$overall$failed, as.integer(i == 3))
  })
  expect_equal(job$review_records, 1)
  expect_equal(cn_audit(job)$overall$failed, 1)
  expect_identical(cn_check(job, c(.default = 1, x = .5)), job)
  expect_error(cn_check(job, c(x = .6)), class = "cn_quality_error")
  expect_error(cn_check(job, c(unknown = .2)), "threshold")
  result$cleaned$x__value[1] <- NA_real_
  expect_error(cn_audit(result), "unmodified")
  job$rows <- 999
  expect_error(cn_stream_verify(out, job), "metadata")
})

test_that("records span scanner blocks, CRLF, quotes and text separators", {
  path <- tempfile(fileext = ".csv")
  tsv <- tempfile(fileext = ".tsv")
  out <- tempfile()
  on.exit(unlink(c(path, tsv, out), recursive = TRUE))
  prefix <- 'id,x\r\n"'
  text <- strrep("a", 1048576 - nchar(prefix) - 1L)
  writeBin(charToRaw(paste0(prefix, text, '""b\r\nc",3\r\n"001",4')), path)
  expect_equal(cncleanr:::cn_check_quotes(path), 3)
  x <- read_cn_table(path, "x")
  clean_cn_csv_stream(path, "x", out, chunk_size = 1)
  expect_identical(collect_cn_stream(out)$cleaned, x$cleaned)
  expect_equal(x$cleaned$x__value, c(3,4))
  writeLines(c("id\tx", '001\t"12"3'), tsv)
  expect_error(read_cn_table(tsv, "x"), "record 2.*field 2")
  writeLines(c("id\tx", '"a\tb"\t12'), tsv)
  expect_equal(read_cn_table(tsv, "x")$cleaned$x__value, 12)
})

test_that("interrupted progress resumes once and verifies logical totals", {
  path <- tempfile(fileext = ".csv")
  out <- tempfile()
  on.exit(unlink(c(path, out, paste0(out, ".work")), recursive = TRUE))
  writeLines(c("a,b", "x,y", "3,4", "bad,6"), path)
  run <- function(...) clean_cn_csv_stream(path, c("a","b"), out, chunk_size = 1, ...)
  expect_error(run(progress = function(event) stop("cancelled")), "cancelled")
  expect_false(dir.exists(paste0(out, ".lock")))
  seen <- numeric()
  job <- run(resume = TRUE, progress = function(event) {
    if (event$stage == "parsed") seen <<- c(seen, event$rows)
  })
  expect_equal(seen, c(2,3))
  expect_equal(cn_audit(job)$overall$review_records, 2)
  expect_equal(sum(cn_audit(job)$reasons$count), 3)
  expect_true(cn_stream_verify(out, deep = TRUE))
  expect_identical(run(resume = TRUE), job)
  tampered <- job
  tampered$summary$parsed[1] <- 0
  expect_error(cn_check(tampered), "metadata")
  tampered <- job
  tampered$review_records <- 3
  saveRDS(tampered, file.path(out, "manifest.rds"))
  expect_error(cn_stream_verify(out), "metadata")
})

test_that("quality checks validate thresholds and derived values", {
  d <- data.frame(a = c("1", "bad"), b = c("1-2","3-4"), c = c("5+", "6"))
  x <- clean_cn_table(d, cn_spec(names(d), c("number", "range", "quantity")))
  failure <- tryCatch(cn_check(x, min_success = c(a = .9), min_coverage = c(a = .75)),
                      cn_quality_error = identity)
  expect_true(failure$fields$failed_success)
  expect_true(failure$fields$failed_coverage)
  expect_equal(failure$fields$min_success, .9)
  expect_error(cn_check(x, c(a = 0, a = 1)), "threshold")
  expect_error(cn_check(x, c(0,1)), "threshold")
  broken <- x
  broken$cleaned$b__upper[1] <- 0
  expect_error(cn_audit(broken), "unmodified")
  broken <- x
  broken$cleaned$c__qualifier[1] <- "invalid"
  expect_error(cn_audit(broken), "unmodified")
  broken <- x
  broken$cleaned$.source_row <- c(2,2)
  expect_error(cn_audit(broken), "unmodified")
  expect_error(clean_cn_table(d, cn_spec("a", missing = list("x")), missing = list("y")),
               "only one")
})

test_that("rules and diagnostics agree across chunk sizes", {
  input <- tempfile(fileext = ".csv")
  root <- tempfile()
  on.exit(unlink(c(root, input), recursive = TRUE))
  set.seed(3301)
  d <- data.frame(id = sprintf("%03d", sample(10, 75, TRUE)),
    a = sample(c("15", "15%", "bad", "5万", "secret"), 75, TRUE),
    b = sample(c("1-2", "大于3", "1%-3%", "wrong", "NA"), 75, TRUE))
  spec <- cn_spec(c("a","b"), c("number","range"), format = c("percent_points","ratio"),
                  missing = list(a = "secret"))
  write.csv(d, input, row.names = FALSE, fileEncoding = "UTF-8")
  ref <- clean_cn_table(d, spec, "id")
  expect_identical(read_cn_table(input, spec, "id"), ref)
  for (n in c(1,2,7,10000)) {
    target <- file.path(root, as.character(n))
    job <- clean_cn_csv_stream(input,spec,target,"id",chunk_size = n)
    value <- collect_cn_stream(target)
    expect_identical(value$cleaned, ref$cleaned)
    expect_equal(value$summary, ref$summary)
    expect_equal(cn_audit(job)$overall, cn_audit(ref)$overall)
    expect_identical(value$spec, ref$spec)
    expect_true(cn_stream_verify(target, deep = TRUE))
  }
})

test_that("compressed batches replay and compare with uncompressed data", {
  path <- tempfile(fileext = ".csv")
  out <- tempfile()
  on.exit(unlink(c(path, out), recursive = TRUE))
  writeLines(c("x", "1", "2", "3"), path)
  pause <- clean_cn_csv_stream(path, "x", out, chunk_size = 2, compress = TRUE, max_chunks = 1)
  expect_error(cn_audit(pause), "completed")
  expect_error(clean_cn_csv_stream(path, "x", out, chunk_size = 2, resume = TRUE), "changed")
  job <- clean_cn_csv_stream(path, "x", out, chunk_size = 2, resume = TRUE, compress = TRUE)
  expect_true(cn_stream_verify(out, deep = TRUE))
  expect_equal(collect_cn_stream(out)$cleaned$x__value, 1:3)
  expect_identical(cn_check(job), job)
})

test_that("failed exports release locks and preserve committed chunks", {
  path <- tempfile(fileext = ".csv")
  out <- tempfile()
  on.exit(unlink(c(path, out, paste0(out, ".work")), recursive = TRUE))
  writeLines(c("x","3","4"),path)
  interrupt <- function(e) {
    if (e$stage == "export") stop("export paused")
  }
  expect_error(clean_cn_csv_stream(path,"x",out,progress = interrupt),"export paused")
  expect_false(dir.exists(paste0(out,".lock")))
  expect_false(dir.exists(out))
  job <- clean_cn_csv_stream(path,"x",out,resume = TRUE)
  expect_equal(job$rows,2)
})

test_that("single columns distinguish quoted empty records from blank lines", {
  input <- tempfile(fileext = ".csv")
  root <- tempfile()
  on.exit(unlink(c(input, root), recursive = TRUE))
  writeLines(c("x", '""', "", '"a', "", 'b"', '"a""b"', "3"), input)
  ref <- read_cn_table(input, "x")
  expect_identical(ref$cleaned$x, c("", "a\n\nb", 'a"b', "3"))
  for (n in c(1, 2, 10)) {
    path <- file.path(root, as.character(n))
    clean_cn_csv_stream(input, "x", path, chunk_size = n)
    expect_identical(collect_cn_stream(path)$cleaned, ref$cleaned)
  }
})
