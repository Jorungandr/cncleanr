test_that("audits detect contradictory rules and per-field reasons", {
  x <- clean_cn_table(data.frame(a = c("bad", "bad"), b = c("?", "2")), c("a", "b"))
  expect_equal(cn_audit(x)$overall$failed, 3)
  bad <- x
  bad$summary$unit[1] <- "%"
  expect_error(cn_check(bad, 0), "unmodified")
  bad <- x
  bad$reasons$count <- rev(bad$reasons$count)
  expect_error(cn_audit(bad), "unmodified")
  bad <- x
  bad$review$reason[2] <- "changed"
  expect_error(cn_audit(bad), "unmodified")
  bad <- x
  bad$reasons <- rbind(x$reasons, x$reasons[1, ])
  bad$reasons$count[c(1, 3)] <- 1
  expect_error(cn_audit(bad), "unmodified")
})

test_that("deep verification checks rules and reasons against batches", {
  f <- tempfile(fileext = ".csv")
  d <- tempfile()
  on.exit(unlink(c(f, d), recursive = TRUE))
  writeLines(c("x", "bad", "15", "bad"), f)
  job <- clean_cn_csv_stream(f, cn_spec("x", format = "ratio"), d, chunk_size = 1)
  expect_true(cn_stream_verify(d, deep = TRUE))
  bad <- job
  bad$summary$parser <- "range"
  expect_error(cn_check(bad, 0), "metadata")
  bad <- job
  bad$reasons$count <- c(1)
  bad$reasons <- rbind(bad$reasons, bad$reasons)
  expect_error(cn_audit(bad), "metadata")
  # Simulate internally inconsistent output with matching file checksums.
  part <- file.path(d, job$files$path[5])
  original <- readRDS(part)
  replace_batch <- function(batch) {
    saveRDS(batch, part)
    job$files$bytes[5] <- file.size(part)
    job$files$md5[5] <- unname(tools::md5sum(part))
    saveRDS(job, file.path(d, "manifest.rds"))
    expect_true(cn_stream_verify(d))
  }
  changed <- original
  changed$spec$format <- "percent_points"
  replace_batch(changed)
  expect_error(cn_stream_verify(d, deep = TRUE), "chunk 1")
  changed <- original
  changed$review$reason <- changed$reasons$reason <- "different"
  replace_batch(changed)
  expect_error(cn_stream_verify(d, deep = TRUE), "Chunk reasons")
})

test_that("a long quoted field does not consume the next batch", {
  f <- tempfile(fileext = ".csv")
  d <- tempfile()
  on.exit(unlink(c(f, d), recursive = TRUE))
  text <- paste(rep("abc", 4097L), collapse = "\n")
  writeLines(c("x", paste0('"', text, '"'), '""', "42"), f)
  job <- clean_cn_csv_stream(f, "x", d, chunk_size = 1L)
  expect_equal(job$rows, 3)
  expect_identical(collect_cn_stream(d)$cleaned$x, c(text, "", "42"))
  expect_true(cn_stream_verify(d, deep = TRUE))
})
