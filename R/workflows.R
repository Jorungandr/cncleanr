#' Build a reusable column specification
#'
#' @param column Unique input column names in processing order.
#' @param parser One parser name or one per column: number, quantity or range.
#' @param unit One unit or one per column. Use "auto" for header detection,
#'   "" for no scaling, "%" for percentage points, or a supported monetary unit.
#' @param format One mode or one per column. Native uses the unit, ratio keeps
#'   bare fractions, percent_points divides bare numbers by 100. Both ratio
#'   modes preserve explicit percentages and reject magnitude units.
#' @param missing Named list of marker vectors or one vector per field in a list.
#' @return A plain data frame accepted by [clean_cn_table()], [cn_mutate()]
#'   and [read_cn_table()]. A scalar setting applies to every selected column.
#' @examples
#' spec <- cn_spec(c("amount", "estimate"), c("number", "quantity"))
#' clean_cn_table(data.frame(amount = "3", estimate = "5+"), spec)$summary
#' @export
cn_spec <- function(column, parser = "number", unit = "auto",
                    format = "native", missing = NULL) {
  if (!is.character(column) || !is.null(dim(column)) || !length(column) ||
      anyNA(column) || any(!nzchar(column)) || anyDuplicated(column))
    stop("Supply unique, nonempty column names.", call. = FALSE)
  expand <- function(x, name) {
    if (!is.character(x) || !is.null(dim(x)) || anyNA(x) ||
        !length(x) %in% c(1L, length(column)))
      stop(name, " must have one string or one per column.", call. = FALSE)
    rep_len(x, length(column))
  }
  parser <- expand(parser, "parser")
  unit <- expand(unit, "unit")
  if (any(!parser %in% c("number", "quantity", "range")))
    stop("Expected number, quantity or range.", call. = FALSE)
  for (value in setdiff(unit, c("", "auto", "%"))) cn_header_multiplier(value)
  spec <- data.frame(column = unname(column), parser = parser, unit = unit,
                     stringsAsFactors = FALSE)
  spec$format <- expand(format, "format")
  cn_rules(spec, missing, resolve = FALSE)
}

#' Append parsed columns in a data-frame pipeline
#'
#' @param data A data frame, tibble or data.table. Original columns are retained.
#' @inheritParams clean_cn_table
#' @param strict When true, stop on failed cells with a `cn_parse_error`
#'   condition carrying the full review table in `review`. When false,
#'   return status columns and warn once if any cells failed.
#' @return The input table with derived value, qualifier or bound columns
#'   and status columns appended. Existing groups are preserved. Columns
#'   are parsed across the entire table. For a separate review table and
#'   counts use [clean_cn_table()].
#' @examples
#' d <- data.frame(amount = c("3", "4"))
#' cn_mutate(d, "amount")
#' @export
cn_mutate <- function(data, spec, strict = TRUE, chunk_size = 10000L, missing = NULL) {
  if (!is.logical(strict) || length(strict) != 1L || is.na(strict) || !is.null(dim(strict)))
    stop("strict must be TRUE or FALSE.", call. = FALSE)
  result <- clean_cn_table(data, spec, chunk_size = chunk_size, missing = missing)
  if (nrow(result$review)) {
    message <- sprintf("%d field values need review. First failure at row %d in %s.",
                       nrow(result$review), result$review$source_row[1L], result$review$field[1L])
    if (strict) {
      condition <- structure(list(message = message, call = NULL, review = result$review),
                             class = c("cn_parse_error", "error", "condition"))
      stop(condition)
    }
    warning(message, call. = FALSE)
  }
  added <- setdiff(names(result$cleaned), c(".source_row", names(data)))
  if (inherits(data, "data.table")) {
    if (!requireNamespace("data.table", quietly = TRUE))
      stop("Install data.table to append to a data.table.", call. = FALSE)
    data <- data.table::copy(data)
    for (name in added) data.table::set(data, j = name, value = result$cleaned[[name]])
  } else {
    for (name in added) data[[name]] <- result$cleaned[[name]]
  }
  data
}

#' Require minimum quality in every selected column
#'
#' @param x A result from [clean_cn_table()] or a completed stream manifest.
#' @details Thresholds may be scalars or named vectors of per-column limits.
#'   Use .default for unspecified columns. Otherwise omitted fields use
#'   the argument default (one for success and zero for coverage).
#' @param min_success Minimum parsed fraction of nonmissing values.
#' @param min_coverage Minimum parsed fraction of all values.
#' @return Invisibly returns x on success. Otherwise raises a
#'   `cn_quality_error` with a `fields` data frame of deficient columns.
#'   A zero threshold disables that check. Undefined rates fail enabled checks.
#' @examples
#' x <- clean_cn_table(data.frame(a = c("1", "bad")), "a")
#' cn_check(x, min_success = 0.5)
#' @export
cn_check <- function(x, min_success = 1, min_coverage = 0) {
  fields <- cn_audit(x, top = 0)$by_field
  limits <- function(limit, fallback) {
    if (!is.numeric(limit) || is.object(limit) || !length(limit) ||
        !is.null(dim(limit)) || any(!is.finite(limit) | limit < 0 | limit > 1))
      stop("Thresholds must be numbers between zero and one.", call. = FALSE)
    if (is.null(names(limit)) && length(limit) == 1L) return(rep(limit, nrow(fields)))
    keys <- names(limit)
    if (is.null(keys) || anyDuplicated(keys) || anyNA(keys) || any(!nzchar(keys)) ||
        !all(keys %in% c(".default", fields$field)))
      stop("Invalid threshold names. Use selected columns or .default.", call. = FALSE)
    if (".default" %in% keys) fallback <- limit[[".default"]]
    result <- rep(fallback, nrow(fields))
    selected <- intersect(fields$field, setdiff(keys, ".default"))
    result[match(selected, fields$field)] <- limit[selected]
    result
  }
  min_success <- limits(min_success, 1)
  min_coverage <- limits(min_coverage, 0)
  below <- function(rate, limit) limit > 0 & (is.na(rate) | rate < limit)
  fields$min_success <- min_success
  fields$min_coverage <- min_coverage
  fields$failed_success <- below(fields$success_rate, min_success)
  fields$failed_coverage <- below(fields$coverage, min_coverage)
  failed <- fields$failed_success | fields$failed_coverage
  if (any(failed)) {
    message <- paste("Quality thresholds failed for", paste(fields$field[failed], collapse = ", "))
    stop(structure(list(message = message, call = NULL, fields = fields[failed, , drop = FALSE]),
                   class = c("cn_quality_error", "error", "condition")))
  }
  invisible(x)
}
