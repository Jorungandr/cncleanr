test_that("table headers and explicit cell scales are applied once", {
  d <- data.frame(id = c("01", "02", "03"), amount = factor(c("3", "4万元", "2亿元")),
                  rate = c("15", "15％", "R M B15"), other = as.Date("2026-01-01"))
  names(d)[2:3] <- c("收入（万元）", "增长率【％】")
  fields <- names(d)[2:3]
  x <- clean_cn_table(d, fields, "id", chunk_size = 1)
  expect_identical(x, clean_cn_table(d, fields, "id"))
  expect_identical(x$cleaned[names(d)], d)
  expect_identical(x$spec$unit, c("万元", "%"))
  expect_equal(x$cleaned[["收入（万元）__value"]], c(30000, 40000, NA))
  expect_equal(x$cleaned[["增长率【％】__value"]], c(.15, .15, NA))
  expect_identical(x$review$id, c("03", "03"))
  expect_equal(x$summary$failed, c(1, 1))
  expect_equal(sum(x$reasons$count), 2)
  expect_error(clean_cn_table(d, "other"), "other")
  expect_error(clean_cn_table(d, c("id", "id")), "unique")
  expect_equal(nrow(clean_cn_table(d[0, ], fields)$cleaned), 0)
})

test_that("numeric columns, overrides and range bounds follow header rules", {
  d <- data.frame(a = c(2, NA), b = c("10-20", "10%-20%"), c = c(.15, .25))
  names(d) <- c("a [千元]", "b (%)", "c（%）")
  spec <- data.frame(column = names(d), parser = c("number", "range", "number"),
                     unit = c("auto", "auto", ""))
  x <- clean_cn_table(d, spec)
  expect_equal(x$cleaned[["a [千元]__value"]], c(2000, NA))
  expect_equal(x$cleaned[["b (%)__lower"]], c(.1, .1))
  expect_equal(x$cleaned[["b (%)__upper"]], c(.2, .2))
  expect_identical(x$cleaned[["c（%）__value"]], d[[3]])
  expect_equal(clean_cn_table(d, names(d)[3])$cleaned[[5]], c(.0015, .0025))
})
