test_that("CSV block scanner handles split CRLF and doubled quotes across boundaries", {
  scan_block <- function(bytes, sep, state) {
    .Call(cncleanr:::C_csv_block, bytes, charToRaw(sep), state)
  }

  # Split CRLF between two 1-byte blocks inside a 2-column CSV.
  csv_bytes <- charToRaw("id,val\r\n1,2\r\n3,4")
  state <- c(0, 1, 1, 0, 0, 1, 0)
  for (b in csv_bytes) state <- scan_block(b, ",", state)
  end_state <- scan_block(raw(), ",", state)
  expect_identical(end_state[2L], 4) # 3 logical records + 1

  # Split doubled quote "" inside a quoted field across block boundaries.
  quoted_bytes <- charToRaw("id,note\n1,\"a\"\"b\"\n2,\"c\"")
  state <- c(0, 1, 1, 0, 0, 1, 0)
  for (b in quoted_bytes) state <- scan_block(b, ",", state)
  end_state <- scan_block(raw(), ",", state)
  expect_identical(end_state[2L], 4)
})

test_that("read_cn_table handles UTF-8 BOM TSV and rejects malformed TSV quotes", {
  work_dir <- tempfile("cncleanr-tsv-")
  dir.create(work_dir)
  on.exit(unlink(work_dir, recursive = TRUE), add = TRUE)

  bom_tsv <- file.path(work_dir, "bom.tsv")
  writeBin(c(as.raw(c(239L, 187L, 191L)), charToRaw("id\tval\n001\t3\n002\t4\n")), bom_tsv)
  res <- read_cn_table(bom_tsv, "val", id_column = "id")
  expect_identical(res$cleaned$id, c("001", "002"))
  expect_identical(res$cleaned$val__value, c(3, 4))

  bad_tsv <- file.path(work_dir, "bad.tsv")
  writeBin(charToRaw("id\tval\n1\t1\"2\"3\n"), bad_tsv)
  expect_error(read_cn_table(bad_tsv, "val"), "record 2, field 2")
})
