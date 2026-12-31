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
