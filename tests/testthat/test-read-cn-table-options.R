test_that("read_cn_table validates skip and range options", {
  path <- tempfile(fileext = ".csv")
  on.exit(unlink(path), add = TRUE)
  writeLines(c("Report Title", "Generated 2026", "id,amount", "001,3\u4e07", "002,4"), path)

  expect_error(read_cn_table(path, "amount", skip = -1), "skip")
  expect_error(read_cn_table(path, "amount", skip = 1.5), "skip")
  expect_error(read_cn_table(path, "amount", skip = NA_integer_), "skip")
  expect_error(read_cn_table(path, "amount", range = "A1:B3"), "Excel")

  res <- read_cn_table(path, "amount", id_column = "id", skip = 2L)
  expect_identical(res$cleaned$id, c("001", "002"))
  expect_identical(res$cleaned$amount__value, c(30000, 4))
  expect_identical(res$cleaned$.source_row, c(1L, 2L))
})

test_that("read_cn_table supports skip on TSV files", {
  path <- tempfile(fileext = ".tsv")
  on.exit(unlink(path), add = TRUE)
  writeLines(c("Note line", "id\tamount", "001\t2\u4e07", "002\t5"), path)

  res <- read_cn_table(path, "amount", id_column = "id", skip = 1L)
  expect_identical(res$cleaned$id, c("001", "002"))
  expect_identical(res$cleaned$amount__value, c(20000, 5))
})

test_that("read_cn_table validates quotes and encoding after skipped preamble", {
  work_dir <- tempfile("cncleanr-skip-check-")
  dir.create(work_dir)
  on.exit(unlink(work_dir, recursive = TRUE), add = TRUE)

  # Preamble with odd quote is ignored when skipped.
  ok_csv <- file.path(work_dir, "ok.csv")
  writeLines(c("Report \"Title", "Generated 2026", "id,amount", "001,3", "002,4"), ok_csv)
  res <- read_cn_table(ok_csv, "amount", id_column = "id", skip = 2L)
  expect_identical(res$cleaned$amount__value, c(3, 4))

  # Malformed quote after skipped preamble must still be rejected.
  bad_csv <- file.path(work_dir, "bad.csv")
  writeLines(c("Report Title", "Generated 2026", "id,amount", "001,1\"2\"3"), bad_csv)
  expect_error(read_cn_table(bad_csv, "amount", skip = 2L), "record 2, field 2")

  # Invalid UTF-8 after skipped preamble must still be rejected.
  bad_utf8 <- file.path(work_dir, "bad-utf8.csv")
  writeBin(c(charToRaw("Title\nid,amount\n001,12"), as.raw(0xff)), bad_utf8)
  expect_error(read_cn_table(bad_utf8, "amount", skip = 1L), "record 2, field 2")
})

test_that("read_cn_table supports n_max previews and validates n_max", {
  path <- tempfile(fileext = ".csv")
  on.exit(unlink(path), add = TRUE)
  writeLines(c("id,amount", "001,1", "002,2", "003,3"), path)

  expect_error(read_cn_table(path, "amount", n_max = -1), "n_max")
  expect_error(read_cn_table(path, "amount", n_max = 1.5), "n_max")
  expect_error(read_cn_table(path, "amount", n_max = NA_real_), "n_max")

  preview <- read_cn_table(path, "amount", id_column = "id", n_max = 2L)
  expect_identical(preview$cleaned$id, c("001", "002"))
  expect_identical(preview$cleaned$amount__value, c(1, 2))

  empty <- read_cn_table(path, "amount", id_column = "id", n_max = 0L)
  expect_identical(nrow(empty$cleaned), 0L)
})
