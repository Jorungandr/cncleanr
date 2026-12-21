test_that("audits count failed cells and affected records separately", {
  d <- data.frame(id = rep("01", 5), a = c("bad", "no", "bad", "2", NA),
                  b = c("no", "3", "4", NA, NA))
  x <- clean_cn_table(d, c("a", "b"), "id", chunk_size = 2)
  a <- cn_audit(x, top = 1)
  expect_identical(a$review, x$review)
  expect_equal(a$overall$review_records, 3)
  expect_equal(a$overall$failed, 4)
  expect_equal(a$overall$success_rate, 3/7)
  expect_equal(a$overall$coverage, .3)
  expect_equal(a$by_field$success_rate, c(.25, 2/3))
  expect_equal(a$frequent$raw, c("bad", "no"))
  expect_equal(a$frequent$count, c(2, 1))
  expect_equal(sum(a$reasons$count), 4)
  expect_equal(nrow(cn_audit(x, 0)$frequent), 0)
  expect_error(cn_audit(x, -1), "top")
  expect_error(cn_audit(x, 1.2), "top")
  expect_error(cn_audit(d), "clean_cn_table")
  x$review$source_row[1] <- 4
  expect_error(cn_audit(x), "unmodified")
})

test_that("empty and all-missing columns have defined coverage semantics", {
  for (n in 0:1) {
    x <- clean_cn_table(data.frame(a = rep(NA_character_, n)), "a")
    report <- cn_audit(x)
    expect_identical(report$overall$success_rate, NA_real_)
    expect_identical(report$overall$coverage, if (n) 0 else NA_real_)
    expect_equal(nrow(report$reasons), 0)
    expect_equal(nrow(report$frequent), 0)
  }
})

test_that("ties retain first occurrence and stale counts are rejected", {
  x <- clean_cn_table(data.frame(a = c("zzz", "aaa")), "a")
  expect_identical(cn_audit(x)$frequent$raw, c("zzz", "aaa"))
  x$summary$failed <- 0
  expect_error(cn_audit(x), "unmodified")
})
