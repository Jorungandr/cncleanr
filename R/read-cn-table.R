#' Import and clean a local CSV, TSV or Excel table
#'
#' @param path Local path ending in .csv, .tsv, .xls or .xlsx.
#' @inheritParams clean_cn_table
#' @param sheet Excel sheet name or positive position. Defaults to the first sheet.
#' @param encoding Text file encoding, default UTF-8. Excel uses readxl.
#' @param skip Non-negative integer number of leading lines (CSV/TSV) or rows
#'   (Excel) to skip before the header. Defaults to `0L`.
#' @param range Optional Excel cell range passed to `readxl::read_excel()`.
#'   Only accepted for `.xls` and `.xlsx` files.
#' @param n_max Maximum number of data rows to read after the header.
#'   Defaults to `Inf` (all rows). Useful for quick previews before full import.
#' @details Text files are read as character data with literal missing markers.
#'   Excel requires the optional readxl package. Excel numeric cells contain
#'   stored values, so display formats (leading zeros or percentages) may be
#'   lost. For Excel percent headers specify the unit explicitly: use an empty
#'   unit for stored fractions or "%" for percentage points. The entire file
#'   is loaded into memory. Source rows are logical data records after headers.
#' @return The same list as [clean_cn_table()].
#' @examples
#' path <- tempfile(fileext = ".csv")
#' writeLines(c("id,amount", "001,3", "002,4"), path)
#' read_cn_table(path, "amount", id_column = "id")$cleaned
#' unlink(path)
#' @export
read_cn_table <- function(path, spec, id_column = NULL, sheet = NULL,
                          encoding = "UTF-8", chunk_size = 10000L, missing = NULL,
                          skip = 0L, range = NULL, n_max = Inf) {
  if (!is.character(path) || length(path) != 1L || is.na(path) || !is.null(dim(path)) ||
      !file.exists(path) || dir.exists(path))
    stop("Supply a readable local file path.", call. = FALSE)
  if (!is.numeric(skip) || is.object(skip) || length(skip) != 1L ||
      !is.null(dim(skip)) || is.na(skip) || !is.finite(skip) ||
      skip < 0 || skip != trunc(skip) || skip > .Machine$integer.max)
    stop("`skip` must be a non-negative integer.", call. = FALSE)
  skip <- as.integer(skip)
  if (!is.numeric(n_max) || is.object(n_max) || length(n_max) != 1L ||
      !is.null(dim(n_max)) || is.na(n_max) || n_max < 0 ||
      (is.finite(n_max) && (n_max != trunc(n_max) || n_max > .Machine$integer.max)))
    stop("`n_max` must be Inf or a non-negative integer.", call. = FALSE)
  if (!is.null(range) && (!is.character(range) || length(range) != 1L ||
      is.na(range) || !nzchar(range) || !is.null(dim(range))))
    stop("`range` must be NULL or a single nonempty Excel cell range.", call. = FALSE)
  ext <- tolower(tools::file_ext(path))
  excel <- ext %in% c("xls", "xlsx")
  if (excel) {
    if (!requireNamespace("readxl", quietly = TRUE))
      stop("Install readxl to import Excel files.", call. = FALSE)
    raw <- readxl::read_excel(path, sheet = sheet, range = range, skip = skip,
                              n_max = n_max, col_types = "text", na = character(),
                              trim_ws = FALSE, .name_repair = "minimal")
    if (is.character(spec)) spec <- cn_spec(spec)
    if (is.data.frame(spec) && is.character(spec$column) && !anyNA(spec$column)) {
      auto <- if ("unit" %in% names(spec)) spec$unit == "auto" else TRUE
      percent <- vapply(spec$column, cn_table_unit, character(1)) == "%"
      if (any(auto & percent, na.rm = TRUE))
        stop("Set an explicit Excel percent unit for ",
             paste(spec$column[which(auto & percent)], collapse = ", "), call. = FALSE)
    }
  } else {
    if (!ext %in% c("csv", "tsv") || !is.null(sheet) || !is.null(range))
      stop("Use CSV, TSV, XLS or XLSX. Only Excel accepts sheet and range.", call. = FALSE)
    if (!is.character(encoding) || length(encoding) != 1L || is.na(encoding) ||
        !nzchar(encoding) || !is.null(dim(encoding)))
      stop("Supply a file encoding.", call. = FALSE)
    sep <- if (ext == "csv") "," else "\t"
    records <- cn_check_quotes(path, sep, encoding, skip = skip)
    connection <- file(path, "rt", encoding = encoding)
    on.exit(close(connection))
    if (skip > 0L) readLines(connection, n = skip, warn = FALSE)
    raw <- cn_stream_read(connection, 0L, sep = sep)
    if (nrow(raw) != records - 1)
      stop("The decoded record count differs from the validated file.", call. = FALSE)
    if (is.finite(n_max) && nrow(raw) > n_max)
      raw <- raw[seq_len(as.integer(n_max)), , drop = FALSE]
  }
  clean_cn_table(raw, spec, id_column, chunk_size, missing)
}

cn_check_quotes <- function(input, sep = ",", encoding = "UTF-8", skip = 0L) {
  # Decode other encodings before scanning so multibyte code units cannot
  # be mistaken for quotes or delimiters.
  key <- toupper(encoding)
  if (key == "UTF8") key <- "UTF-8"
  bytes_mode <- key %in% c("UTF-8", "UTF-8-BOM", "GB18030", "LATIN1")
  connection <- if (bytes_mode) file(input, "rb") else file(input, "rt", encoding = encoding)
  on.exit(close(connection))
  if (skip > 0L) {
    if (bytes_mode) {
      # Skip physical lines (LF or CRLF) without validating preamble quotes/widths.
      remaining <- as.integer(skip)
      buf <- raw()
      while (remaining > 0L) {
        chunk <- readBin(connection, "raw", n = 65536L)
        if (!length(chunk)) break
        buf <- c(buf, chunk)
        lf <- which(buf == as.raw(0x0a))
        if (length(lf) >= remaining) {
          pos <- lf[remaining]
          remainder <- if (pos < length(buf)) buf[(pos + 1L):length(buf)] else raw()
          seek(connection, where = seek(connection) - length(remainder))
          remaining <- 0L
        } else {
          remaining <- remaining - length(lf)
          buf <- raw()
        }
      }
    } else {
      readLines(connection, n = as.integer(skip), warn = FALSE)
    }
  }
  codec <- if (key %in% c("UTF-8", "UTF-8-BOM")) 1 else if (key == "GB18030") 2 else 0
  state <- c(0, 1, 1, 0, 0, codec, 0)
  delimiter <- charToRaw(sep)
  first <- skip == 0L
  repeat {
    if (bytes_mode) {
      block <- readBin(connection, "raw", n = 1048576L)
    } else {
      lines <- readLines(connection, n = 1024L, warn = FALSE)
      block <- if (length(lines)) charToRaw(paste0(paste(lines, collapse = "\n"), "\n")) else raw()
    }
    if (first && codec == 1 && identical(block[seq_len(min(3L, length(block)))],
                           as.raw(c(239, 187, 191)))) block <- block[-(1:3)]
    first <- FALSE
    state <- .Call(C_csv_block, block, delimiter, state)
    if (!length(block)) break
  }
  invisible(state[2L] - 1)
}
