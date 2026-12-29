#' Audit a cleaned table
#'
#' Summarize the original parsing decisions without parsing the input again.
#' @param x An unmodified [clean_cn_table()] result, a batch from
#'   [walk_cn_stream()] or a completed [clean_cn_csv_stream()] manifest.
#'   For a manifest, only the internally checked summary and reason counts are read.
#'   Frequent texts and review rows are NULL. Check files separately using
#'   [cn_stream_verify()]. Older manifests may lack the affected row count.
#' @param top Maximum number of frequent failed texts per field. Use zero
#'   to skip text ranking. Ties follow first occurrence in source order.
#' @return A list of data frames. `overall` counts records, records with
#'   failures, and field values. `by_field` gives the counts by column.
#'   Both include `success_rate` (parsed divided by nonmissing values) and
#'   `coverage` (parsed divided by all values). Rates are fractions, with
#'   NA for an empty denominator. `reasons` ranks all failure reasons across
#'   fields. `frequent` ranks exact failed texts within each field.
#'   `review` retains every failure with its original row and optional ID.
#' @examples
#' d <- data.frame(amount = c("3", "bad", "bad", NA_character_))
#' report <- cn_audit(clean_cn_table(d, "amount"))
#' report$overall
#' report$frequent
#' @export
cn_audit <- function(x, top = 10L) {
  if (!is.numeric(top) || is.object(top) || length(top) != 1L ||
      !is.null(dim(top)) || !is.finite(top) || top < 0 || top != trunc(top))
    stop("Supply a nonnegative integer for top.", call. = FALSE)
  if (is.list(x) && !is.null(x[["status"]]) && !is.null(x$summary) && !is.data.frame(x)) {
    if (!identical(x$status, "completed")) stop("Expected a completed job.", call. = FALSE)
    cn_manifest_counts(x)
    counts <- x$summary
    affected <- if (is.null(x$review_records)) NA_real_ else x$review_records
    overall <- data.frame(records = x$rows, review_records = affected,
      total = sum(counts$total), parsed = sum(counts$parsed),
      missing = sum(counts$missing), failed = sum(counts$failed))
    keys <- unique(x$reasons$reason)
    totals <- if (length(keys)) as.numeric(rowsum(x$reasons$count,
      match(x$reasons$reason, keys), reorder = FALSE)) else numeric()
    reasons <- data.frame(reason = keys, count = totals, stringsAsFactors = FALSE)
    reasons <- reasons[order(-totals), , drop = FALSE]
    rownames(reasons) <- NULL
    return(list(overall = cn_rates(overall), by_field = cn_rates(counts),
                reasons = reasons, frequent = NULL, review = NULL))
  }
  invalid <- function() stop("Expected an unmodified clean_cn_table() result.", call. = FALSE)
  if (!is.list(x) || !all(c("cleaned", "summary", "review", "spec") %in% names(x)) ||
      !all(vapply(x[c("cleaned", "summary", "review", "spec")], is.data.frame, logical(1))))
    invalid()
  fields <- x$summary
  review <- x$review
  records <- nrow(x$cleaned)
  positions <- x$cleaned$.source_row
  counts <- c("total", "parsed", "missing", "failed")
  if (!cn_valid_summary(fields, x$spec, x[["reasons"]]) ||
      !nrow(fields) || !all(c("field", counts) %in% names(fields)) ||
      !identical(fields$field, x$spec$column) || anyDuplicated(fields$field) ||
      !all(c("source_row", "field", "raw", "reason", "id") %in% names(review)) ||
      !is.numeric(review$source_row) || !is.character(review$raw) ||
      !is.character(review$reason) || anyNA(review$reason) ||
      !all(review$field %in% fields$field) ||
      !is.numeric(positions) || length(positions) != records ||
      (records > 0 && (!is.finite(positions[1L]) || positions[1L] < 1 ||
       positions[1L] != trunc(positions[1L]) ||
       !identical(as.double(positions), as.double(seq_len(records) + (positions[1L] - 1)))))) invalid()
  frequent <- vector("list", nrow(fields))
  groups <- split(seq_len(nrow(review)), factor(review$field, levels = fields$field))
  for (i in seq_len(nrow(fields))) {
    field <- fields$field[i]
    status <- x$cleaned[[paste0(field, "__status")]]
    rows <- groups[[i]]
    if (length(rows) || nrow(x$reasons)) {
      selected <- x$reasons$field == field
      index <- match(review$reason[rows], x$reasons$reason[selected])
      if (anyNA(index) || any(tabulate(index, sum(selected)) != x$reasons$count[selected])) invalid()
    }
    failed <- which(status == "needs_review")
    if (!is.character(status) || length(status) != records || anyNA(status) ||
        !field %in% names(x$cleaned) ||
        !identical(as.double(positions[failed]), as.double(review$source_row[rows])) ||
        !identical(unname(as.character(x$cleaned[[field]][failed])), unname(review$raw[rows])))
      invalid()
    kind <- fields$parser[i]
    if (!identical(kind, x$spec$parser[i])) invalid()
    keys <- switch(kind, number = "value", quantity = c("value", "qualifier"),
                   range = c("lower", "upper", "lower_inclusive", "upper_inclusive"))
    if (!length(keys)) invalid()
    cols <- paste0(field, "__", keys)
    if (!all(cols %in% names(x$cleaned))) invalid()
    primary <- x$cleaned[[cols[1L]]]
    if (!is.numeric(primary) || any(is.na(primary) != (status != "parsed"))) invalid()
    if (kind != "number") {
      frame <- x$cleaned[cols]
      names(frame) <- keys
      tryCatch(cn_summary(frame), error = function(e) invalid())
    }
    observed <- c(records, sum(status == "parsed"), sum(status == "missing"), length(failed))
    if (sum(observed[-1L]) != records ||
        !identical(as.double(fields[i, counts]), as.double(observed))) invalid()
    if (top > 0 && length(rows)) {
      rank <- cn_audit_rank(review$raw[rows], top)
      frequent[[i]] <- data.frame(field = field, raw = rank$value, count = rank$count,
                                  stringsAsFactors = FALSE)
    }
  }
  texts <- data.frame(field = character(), raw = character(), count = integer())
  if (any(lengths(frequent))) texts <- do.call(rbind, frequent)
  reasons <- cn_audit_rank(review$reason, nrow(review))
  names(reasons)[1L] <- "reason"
  overall <- data.frame(records = records, review_records = length(unique(review$source_row)),
                        total = sum(fields$total), parsed = sum(fields$parsed),
                        missing = sum(fields$missing), failed = sum(fields$failed))
  list(overall = cn_rates(overall), by_field = cn_rates(fields), reasons = reasons,
       frequent = texts, review = review)
}

# Check the same metadata before trusting either in-memory or streamed counts.
cn_valid_summary <- function(fields, spec, reasons) {
  plain <- function(x) is.character(x) && is.null(dim(x)) && !anyNA(x)
  labels <- c("field", "parser", "unit")
  if (!is.data.frame(fields) || !is.data.frame(spec) || !is.data.frame(reasons) ||
      anyDuplicated(names(fields)) || anyDuplicated(names(spec)) || anyDuplicated(names(reasons)) ||
      !all(labels %in% names(fields)) || !all(vapply(fields[labels], plain, logical(1))) ||
      !identical(fields$field, spec[["column"]]) || !identical(fields$parser, spec[["parser"]]) ||
      !identical(fields$unit, spec[["unit"]]) || any(!nzchar(fields$field)) ||
      any(!fields$parser %in% c("number", "quantity", "range")) ||
      !all(c("field", "reason", "count") %in% names(reasons)) ||
      !plain(reasons$field) || !plain(reasons$reason) || any(!nzchar(reasons$reason)) ||
      !all(reasons$field %in% fields$field) || !is.numeric(reasons$count) ||
      !is.null(dim(reasons$count)) || any(!is.finite(reasons$count) |
        reasons$count <= 0 | reasons$count != trunc(reasons$count))) return(FALSE)
  !nrow(reasons) || !anyDuplicated(reasons[c("field", "reason")])
}

cn_audit_rank <- function(values, limit) {
  keys <- unique(values)
  counts <- tabulate(match(values, keys), nbins = length(keys))
  index <- order(-counts, seq_along(keys))[seq_len(min(limit, length(keys)))]
  data.frame(value = keys[index], count = counts[index], stringsAsFactors = FALSE)
}

cn_rates <- function(data) {
  available <- data$parsed + data$failed
  data$success_rate <- ifelse(available > 0, data$parsed / available, NA_real_)
  data$coverage <- ifelse(data$total > 0, data$parsed / data$total, NA_real_)
  data
}
