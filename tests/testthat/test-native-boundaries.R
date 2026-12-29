test_that("rounding respects midpoint tails and finite limits after scaling", {
  mid <- "1.00000000000000011102230246251565404236316680908203125"
  for (k in c(0, 200, 1024, 4096)) {
    tie <- paste0(mid, strrep("0", k))
    expect_identical(parse_cn_number(c(tie, paste0(tie, "1")), strict = TRUE),
                     c(1, 1 + 2^-52))
  }
  upper <- c("1.7976931348623158e308", "-1.7976931348623158e308",
             "1.7976931348623158e304\u4e07", "1.7976931348623158e310%")
  expect_identical(parse_cn_number(upper, strict = TRUE), .Machine$double.xmax * c(1,-1,1,1))
  expect_identical(parse_cn_number("2.4703282292062328e-324"), 2^-1074)
  expect_identical(parse_cn_number(c("1e307", "1e308", "1e-308")),
                   c(0x1.c7b1f3cac7433p+1019, 0x1.1ccf385ebc8a0p+1023, 0x0.730d67819e8d2p-1022))
  bad <- suppressWarnings(parse_cn_number(c("1.7976931348623159e308", "2.4703282292062327e-324")))
  expect_identical(cn_problems(bad)$index, 1:2)
})

test_that("partial or malformed multibyte input cannot become a numeric prefix", {
  f <- tempfile(fileext = ".csv")
  d <- tempfile()
  on.exit(unlink(c(f,d), recursive = TRUE))
  for (enc in c("UTF-8","GB18030")) {
    tails <- if (enc == "UTF-8")
      list(194, c(228,184), c(240,144,128), c(237,160,128), c(224,128,128),
           c(244,144,128,128), 255, 128) else list(129, c(129,48), c(129,48,129), c(129,127))
    for (tail in tails) {
      writeBin(c(charToRaw("id,x\n1,123"), as.raw(tail)), f)
      expect_error(read_cn_table(f, "x", encoding = enc), "record 2, field 2")
      expect_error(clean_cn_csv_stream(f, "x", d, encoding = enc), "record 2, field 2")
      expect_false(dir.exists(d))
    }
  }
})

test_that("scanner carries character boundaries and validates private state", {
  scan_block <- function(x, state) .Call(cncleanr:::C_csv_block, x, charToRaw(","), state)
  for (codec in 1:2) {
    start <- c(0,1,1,0,0,codec,0)
    bytes <- if (codec == 1) charToRaw(enc2utf8("\u00a5\u4e07\U00020000")) else
      as.raw(c(129,64,129,48,129,48))
    state <- start
    for (b in bytes) state <- scan_block(b, state)
    expect_identical(scan_block(raw(), state)[2], 2)
    expect_identical(start, c(0,1,1,0,0,codec,0))
  }
  for (value in c(NA_real_, NaN, Inf, -1, .5, 1e300))
    expect_error(scan_block(raw(), c(0,1,1,0,0,1,value)), "scanner state")
})

test_that("normalization survives repeated scratch resets and deferred inputs", {
  x <- rep(c(NA_character_, "\uff11", strrep("\uff12", 342), strrep("a", 1023)), 8)
  ref <- rep(c(NA_character_, "1", strrep("2", 342), strrep("a", 1023)), 8)
  expect_identical(.Call(cncleanr:::C_normalize_characters, x, TRUE), ref)
  expect_identical(.Call(cncleanr:::C_simple_numbers, as.character(1:17000), NA_real_),
                   as.double(1:17000))
})

test_that("resume refuses inconsistent receipts and changed input at export", {
  f <- tempfile(fileext = ".csv")
  d <- tempfile()
  on.exit(unlink(c(f,d,paste0(d,".work")), recursive = TRUE))
  writeLines(c("x","1","2"), f)
  run <- function(...) clean_cn_csv_stream(f,"x",d,chunk_size=1,...)
  pause <- run(max_chunks=1)
  path <- file.path(pause$work,"chunks","part-00000001.rds.receipt")
  original <- readRDS(path)
  saveRDS(list(md5=original$md5,rows=0L),path)
  expect_error(run(resume=TRUE),"row count")
  saveRDS(original,path)
  replace <- function(event) if (event$stage == "export") writeLines(c("x","1","3"),f)
  expect_error(run(resume=TRUE,progress=replace),"Input changed")
  expect_false(dir.exists(d))
  expect_false(dir.exists(paste0(d,".lock")))
  writeLines(c("x","1","2"),f)
  expect_equal(run(resume=TRUE)$rows,2)
  expect_true(cn_stream_verify(d,deep=TRUE))
})
