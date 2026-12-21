test_that("installed streams resume and preserve global positions", {
  path <- tempfile(fileext = ".csv")
  out <- tempfile()
  on.exit(unlink(c(path, out, paste0(out, ".work")), recursive = TRUE))
  d <- data.frame(id = c("001", "002", "002", "004"),
                  "收入（万元）" = c("3", "4万元", "bad", "5"),
                  note = c("a\nb", "b", "c", "d"), check.names = FALSE)
  utils::write.csv(d, path, row.names = FALSE, fileEncoding = "UTF-8")
  field <- names(d)[2L]
  paused <- clean_cn_csv_stream(path, field, out, "id", chunk_size = 2, max_chunks = 1)
  expect_equal(paused$rows, 2)
  expect_identical(paused$status, "paused")
  expect_error(clean_cn_csv_stream(path, field, out, "id", chunk_size = 3, resume = TRUE),
               "changed")
  job <- clean_cn_csv_stream(path, field, out, "id", chunk_size = 2, resume = TRUE)
  expect_true(cn_stream_verify(out))
  expect_identical(job$summary$unit, "万元")
  expect_equal(job$rows, 4)
  visits <- list()
  walk_cn_stream(out, function(batch, i) {
    visits[[i]] <<- batch$cleaned$.source_row
  })
  expect_equal(unlist(visits), 1:4)
  full <- collect_cn_stream(out)
  expect_equal(full$cleaned, clean_cn_table(d, field, "id")$cleaned)
  expect_equal(cn_audit(full)$overall$failed, 1)
  expect_identical(full$review$id, "002")
  expect_equal(full$review$source_row, 3)
  expect_true(cn_stream_verify(out, job))
  damaged <- job
  damaged$files <- damaged$files[-1L, ]
  expect_error(cn_stream_verify(out, damaged), "inventory")
  cat("changed", file = file.path(out, "review.csv"), append = TRUE)
  expect_error(walk_cn_stream(out, function(...) stop("unexpected callback")), "checksum")
})

test_that("streamed formats, empty files and batch callbacks are explicit", {
  input <- tempfile(fileext = ".csv")
  output <- tempfile()
  on.exit(unlink(c(input, output), recursive = TRUE))
  writeLines(c("rate,share", "15,0.15", "15%,15%", "n/a,3万"), input, useBytes = TRUE)
  spec <- cn_spec(c("rate", "share"), unit = "")
  spec$format <- c("percent_points", "ratio")
  spec$missing <- list("n/a", "n/a")
  clean_cn_csv_stream(input, spec, output, chunk_size = 1)
  result <- collect_cn_stream(output)
  expect_equal(result$cleaned$rate__value, c(.15, .15, NA))
  expect_equal(result$cleaned$share__value, c(.15, .15, NA))
  expect_equal(result$summary$missing, c(1, 0))
  expect_equal(result$summary$failed, c(0, 1))
  expect_error(walk_cn_stream(output, function(...) stop("user error")), "user error")
})
