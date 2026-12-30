test_that("stream cleaning recovers cleanly after hard child-process exit", {
  rscript <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
  skip_if_not(file.exists(rscript), "Rscript binary is not available")

  work_dir <- tempfile("cncleanr-recovery-")
  dir.create(work_dir)
  on.exit(unlink(work_dir, recursive = TRUE), add = TRUE)

  input_csv <- file.path(work_dir, "input.csv")
  output_dir <- file.path(work_dir, "out")
  child_script <- file.path(work_dir, "interrupt.R")

  x <- data.frame(
    id = sprintf("%07d", seq_len(1000L)),
    x = rep(c("3\u4e07", "15%", "bad", ""), 250L),
    stringsAsFactors = FALSE
  )
  utils::write.csv(x, input_csv, row.names = FALSE, fileEncoding = "UTF-8")

  writeLines(c(
    "library(cncleanr)",
    "args <- commandArgs(trailingOnly = TRUE)",
    "clean_cn_csv_stream(",
    "  args[1L], 'x', args[2L],",
    "  chunk_size = 100, compress = TRUE,",
    "  progress = function(e) {",
    "    if (e$stage == 'parsed' && e$chunks == 4L) quit('no', status = 42L, runLast = FALSE)",
    "  }",
    ")"
  ), child_script, useBytes = TRUE)

  old_libs <- Sys.getenv("R_LIBS_USER", unset = NA_character_)
  on.exit({
    if (is.na(old_libs)) Sys.unsetenv("R_LIBS_USER") else Sys.setenv(R_LIBS_USER = old_libs)
  }, add = TRUE)
  Sys.setenv(R_LIBS_USER = paste(.libPaths(), collapse = .Platform$path.sep))
  status <- system2(rscript, c("--vanilla", child_script, input_csv, output_dir))
  expect_identical(status, 42L)

  lock_dir <- paste0(output_dir, ".lock")
  expect_true(dir.exists(lock_dir))
  expect_false(dir.exists(output_dir))

  # Resuming while a stale lock exists must fail instead of deleting it.
  expect_error(
    clean_cn_csv_stream(input_csv, "x", output_dir,
                        chunk_size = 100, compress = TRUE, resume = TRUE)
  )
  expect_true(dir.exists(lock_dir))

  # Once the operator archives the stale lock, resume must match a clean run.
  expect_true(file.rename(lock_dir, paste0(lock_dir, ".archived")))
  job <- clean_cn_csv_stream(input_csv, "x", output_dir,
                             chunk_size = 100, compress = TRUE, resume = TRUE)
  expect_true(cn_stream_verify(output_dir, deep = TRUE))
  expect_equal(job$rows, 1000)
  expect_equal(job$chunks, 10)
  expect_identical(
    collect_cn_stream(output_dir)$cleaned,
    clean_cn_table(x, "x")$cleaned
  )
})
