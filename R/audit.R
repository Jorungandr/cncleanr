#' Audit a cleaned table
#'
#' Summarize the original parsing decisions without parsing the input again.
#' @param x An unmodified result from [clean_cn_table()].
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
  invalid <- function() stop("Expected an unmodified clean_cn_table() result.", call. = FALSE)
  if (!is.list(x) || !all(c("cleaned", "summary", "review", "spec") %in% names(x)) ||
      !all(vapply(x[c("cleaned", "summary", "review", "spec")], is.data.frame, logical(1))))
    invalid()
  fields <- x$summary
  review <- x$review
  records <- nrow(x$cleaned)
  counts <- c("total", "parsed", "missing", "failed")
  if (!nrow(fields) || !all(c("field", counts) %in% names(fields)) ||
      !identical(fields$field, x$spec$column) || anyDuplicated(fields$field) ||
      !all(c("source_row", "field", "raw", "reason", "id") %in% names(review)) ||
      !is.numeric(review$source_row) || !is.character(review$raw) ||
      !is.character(review$reason) || anyNA(review$reason) ||
      !all(review$field %in% fields$field) ||
      !is.numeric(x$cleaned$.source_row) ||
      !identical(as.double(x$cleaned$.source_row), as.double(seq_len(records)))) invalid()
  frequent <- vector("list", nrow(fields))
  groups <- split(seq_len(nrow(review)), factor(review$field, levels = fields$field))
  for (i in seq_len(nrow(fields))) {
    field <- fields$field[i]
    status <- x$cleaned[[paste0(field, "__status")]]
    rows <- groups[[i]]
    failed <- which(status == "needs_review")
    if (!is.character(status) || length(status) != records || anyNA(status) ||
        !field %in% names(x$cleaned) ||
        !identical(as.double(failed), as.double(review$source_row[rows])) ||
        !identical(unname(as.character(x$cleaned[[field]][failed])), unname(review$raw[rows])))
      invalid()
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
  rates <- function(data) {
    available <- data$parsed + data$failed
    data$success_rate <- ifelse(available > 0, data$parsed / available, NA_real_)
    data$coverage <- ifelse(data$total > 0, data$parsed / data$total, NA_real_)
    data
  }
  list(overall = rates(overall), by_field = rates(fields), reasons = reasons,
       frequent = texts, review = review)
}

cn_audit_rank <- function(values, limit) {
  keys <- unique(values)
  counts <- tabulate(match(values, keys), nbins = length(keys))
  index <- order(-counts, seq_along(keys))[seq_len(min(limit, length(keys)))]
  data.frame(value = keys[index], count = counts[index], stringsAsFactors = FALSE)
}
