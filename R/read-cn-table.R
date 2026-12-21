#' Import and clean a local CSV, TSV or Excel table
#'
#' @param path Local path ending in .csv, .tsv, .xls or .xlsx.
#' @inheritParams clean_cn_table
#' @param sheet Excel sheet name or positive position. Defaults to the first sheet.
#' @param encoding Text file encoding, default UTF-8. Excel uses readxl.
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
                          encoding = "UTF-8", chunk_size = 10000L, missing = NULL) {
  if (!is.character(path) || length(path) != 1L || is.na(path) || !is.null(dim(path)) ||
      !file.exists(path) || dir.exists(path))
    stop("Supply a readable local file path.", call. = FALSE)
  ext <- tolower(tools::file_ext(path))
  excel <- ext %in% c("xls", "xlsx")
  if (excel) {
    if (!requireNamespace("readxl", quietly = TRUE))
      stop("Install readxl to import Excel files.", call. = FALSE)
    raw <- readxl::read_excel(path, sheet = sheet, col_types = "text", na = character(),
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
    if (!ext %in% c("csv", "tsv") || !is.null(sheet))
      stop("Use CSV, TSV, XLS or XLSX. Only Excel accepts sheet.", call. = FALSE)
    if (!is.character(encoding) || length(encoding) != 1L || is.na(encoding) ||
        !nzchar(encoding) || !is.null(dim(encoding)))
      stop("Supply a file encoding.", call. = FALSE)
    cn_check_quotes(path)
    raw <- withCallingHandlers(
      utils::read.csv(path, sep = if (ext == "csv") "," else "\t", fileEncoding = encoding,
                      colClasses = "character", na.strings = character(), fill = FALSE,
                      check.names = FALSE),
      warning = function(w) {
        if (grepl("incomplete final line", conditionMessage(w), fixed = TRUE))
          invokeRestart("muffleWarning")
        stop(conditionMessage(w), call. = FALSE)
      })
    if (.row_names_info(raw, 1L) > 0L)
      stop("Unexpected extra field in input.", call. = FALSE)
  }
  clean_cn_table(raw, spec, id_column, chunk_size, missing)
}

cn_check_quotes <- function(input) {
  connection <- file(input,'rb')
  on.exit(close(connection))
  parity <- 0
  repeat {
    bytes <- readBin(connection,'raw',n=1048576L)
    if (!length(bytes)) break
    parity <- (parity+sum(bytes==as.raw(34)))%%2
  }
  if (parity!=0) stop('CSV contains an unterminated quoted field.',call.=FALSE)
}
