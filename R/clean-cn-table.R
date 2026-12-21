#' Clean selected columns of a data frame
#'
#' @param raw A data frame. Selected columns accept plain numeric, character
#'   and factor vectors, haven labelled data and all-missing logical columns.
#'   Unselected columns are retained.
#' @param spec A character vector of column names or a data frame with character
#'   columns \code{column}, optional \code{parser} (number, quantity or range)
#'   and optional \code{unit}. The default parser is number. The default unit
#'   \code{"auto"} reads a trailing unit in parentheses or square brackets,
#'   including full-width forms. Recognized units are those of
#'   [parse_cn_number()] and percent. Unknown labels imply no scaling.
#'   An explicit unit overrides detection. An empty string disables detection.
#'   For percent headers bare values are percentage points and explicit
#'   percentages are already scaled. Monetary or magnitude tokens need review.
#' @param id_column Optional name of a column to copy into review records.
#' @param chunk_size Positive integer giving rows per parser call.
#' @param missing Optional list of character missing markers in specification order,
#'   or a named list overriding only selected fields.
#' @return A list with the original and derived columns in \code{cleaned},
#'   problem rows in \code{review}, counts in \code{summary} and \code{reasons},
#'   and the resolved configuration in \code{spec}. Source rows start at one.
#' @examples
#' d <- data.frame("rate (%)" = c("15", "15%", "bad"), check.names = FALSE)
#' result <- clean_cn_table(d, names(d))
#' result$cleaned
#' result$review
#' @export
clean_cn_table <- function(raw, spec, id_column = NULL, chunk_size = 10000L, missing = NULL) {
  scalar_text <- function(x) is.character(x) && length(x)==1L &&
    is.null(dim(x)) && !is.na(x) && nzchar(x)
  if (!is.data.frame(raw)) stop("Expected a data frame.", call. = FALSE)
  raw <- as.data.frame(raw)
  spec <- cn_rules(spec, missing)
  if (!is.null(id_column) && !scalar_text(id_column))
    stop('`id_column` must be NULL or one column name.',call.=FALSE)
  if (!is.numeric(chunk_size) || is.object(chunk_size) || length(chunk_size)!=1L ||
      !is.null(dim(chunk_size)) || is.na(chunk_size) || !is.finite(chunk_size) ||
      chunk_size<1 || chunk_size!=trunc(chunk_size) || chunk_size>.Machine$integer.max)
    stop('`chunk_size` must be a positive representable integer.',call.=FALSE)
  if (anyNA(names(raw)) || anyDuplicated(names(raw)) || any(!nzchar(names(raw))))
    stop('columns must have unique nonempty names.',call.=FALSE)
  absent <- setdiff(spec$column,names(raw))
  if (length(absent))
    stop(paste0('Configured columns are missing: ',paste(absent,collapse=', ')),call.=FALSE)
  if (!is.null(id_column) && !id_column %in% names(raw))
    stop(paste0('ID column is missing: ',id_column),call.=FALSE)
  for (field in unique(c(spec$column, id_column))) {
    x <- raw[[field]]
    if (!is.null(dim(x)) || !(is.factor(x) || inherits(x, "haven_labelled") ||
        (is.logical(x) && !is.object(x) && all(is.na(x))) || (!is.object(x) &&
        (is.character(x) || is.integer(x) || is.double(x)))))
      stop("Unsupported column type for ", field, call. = FALSE)
  }
  formats <- if ("format" %in% names(spec)) spec$format else rep("native", nrow(spec))
  percent <- spec$unit == "%" | formats != "native"
  units <- spec$unit
  units[percent] <- ""
  parsers <- lapply(spec$parser, function(kind) switch(kind,
    number = parse_cn_number, quantity = parse_cn_quantity, range = parse_cn_range))
  missing <- if ("missing" %in% names(spec)) spec$missing else cn_default_markers(nrow(spec))
  templates <- lapply(seq_len(nrow(spec)),function(i) {
    value <- tryCatch(
      parsers[[i]](character(),unit=if(units[i]=='') NULL else units[i],na=missing[[i]]),
      error=function(e) stop(paste0('Configuration for column "',spec$column[i],
        '": ',conditionMessage(e)),call.=FALSE))
    if (is.data.frame(value)) value else data.frame(value=as.numeric(value))
  })
  generated <- unlist(lapply(seq_len(nrow(spec)),function(i)
    paste0(spec$column[i],'__',c(names(templates[[i]]),'status'))),use.names=FALSE)
  if ('.source_row' %in% names(raw) || anyDuplicated(generated) || any(generated %in% names(raw)))
    stop('Generated output columns conflict with input names.',call.=FALSE)
  size <- nrow(raw)
  cleaned <- raw
  cleaned$.source_row <- seq_len(size)
  cleaned <- cleaned[c(".source_row", names(raw))]
  review_parts <- reason_parts <- list()
  summary <- data.frame(field=spec$column,parser=spec$parser,unit=spec$unit,
    total=rep(0,nrow(spec)),parsed=rep(0,nrow(spec)),missing=rep(0,nrow(spec)),failed=rep(0,nrow(spec)))
  starts <- if(size) seq.int(1L,size,by=chunk_size) else integer()
  for (i in seq_len(nrow(spec))) {
    field <- spec$column[i]
    input <- prepare_cn_parse_input(raw[[field]])
    if (is.logical(input)) input <- rep(NA_character_, size)
    values <- lapply(templates[[i]],function(column) {
      result <- vector(typeof(column),size)
      result[] <- NA
      result
    })
    status <- rep('missing',size)
    reason_counts <- stats::setNames(numeric(),character())
    for (start in starts) {
      rows <- seq.int(start,min(size,as.double(start)+chunk_size-1))
      parsed <- suppressWarnings(parsers[[i]](input[rows],
        unit=if(units[i]=='') NULL else units[i],na=missing[[i]]))
      problems <- cn_problems(parsed)
      frame <- if(is.data.frame(parsed)) parsed else data.frame(value=as.numeric(parsed))
      for (column in names(values)) values[[column]][rows] <- frame[[column]]
      status[rows[!is.na(frame[[1L]])]] <- "parsed"
      if (nrow(problems)) {
        source_rows <- rows[problems$index]
        status[source_rows] <- 'needs_review'
        ids <- if(is.null(id_column)) rep(NA_character_,length(source_rows)) else as.character(raw[[id_column]][source_rows])
        review_parts[[length(review_parts)+1L]] <- data.frame(source_row=source_rows,
          id=ids,field=rep(field,length(source_rows)),raw=as.character(raw[[field]][source_rows]),
          reason=problems$reason,stringsAsFactors=FALSE)
        keys <- unique(problems$reason)
        reason_counts[setdiff(keys, names(reason_counts))] <- 0
        reason_counts[keys] <- reason_counts[keys] + tabulate(match(problems$reason, keys))
      }
    }
    summary[i, c("total", "parsed", "missing", "failed")] <-
      list(as.double(size), as.double(sum(status == "parsed")),
           as.double(sum(status == "missing")), as.double(sum(status == "needs_review")))
    for (column in names(values)) cleaned[[paste0(field,'__',column)]] <- values[[column]]
    cleaned[[paste0(field,'__status')]] <- status
    reason_parts[[i]] <- data.frame(field=rep(field,length(reason_counts)),
      reason=names(reason_counts),count=unname(reason_counts),stringsAsFactors=FALSE)
  }
  review <- data.frame(source_row=integer(),id=character(),field=character(),
    raw=character(),reason=character(),stringsAsFactors=FALSE)
  if (length(review_parts)) review <- do.call(rbind,review_parts)
  reasons <- do.call(rbind,reason_parts)
  rownames(review) <- rownames(reasons) <- NULL
  result <- list(cleaned=cleaned,review=review,summary=summary,reasons=reasons,spec=spec)
  if (any(percent)) {
    for (i in which(percent))
      result <- cn_table_percent(result, raw, spec, i, id_column, formats[i] != "ratio")
    result$review <- result$review[order(match(result$review$field, spec$column),
      result$review$source_row), , drop = FALSE]
    rownames(result$review) <- NULL
  }
  result
}


cn_table_unit <- function(field) {
  name <- chartr("\uff08\uff09\uff3b\uff3d\u3010\u3011\uff05", "()[][]%", field)
  name <- trimws(name, whitespace = "[\\h\\v]")
  suffix <- regmatches(name, regexpr("(\\([^()]*\\)|\\[[^][]*\\])$", name))
  if (!length(suffix)) return("")
  unit <- trimws(substr(suffix, 2L, nchar(suffix) - 1L), whitespace = "[\\h\\v]")
  if (unit == "%") return(unit)
  if (is.null(tryCatch(cn_header_multiplier(unit), error = function(e) NULL))) return("")
  unit
}

cn_table_percent <- function(result, raw, spec, i, id_column, scale_points) {
  field <- spec$column[i]
  status <- paste0(field, "__status")
  active <- which(result$cleaned[[status]] == "parsed")
  x <- raw[[field]]
  rows <- active
  invalid <- integer()
  if (!is.numeric(x) && length(active)) {
    original <- as.character(x[active])
    text <- unique(original)
    index <- match(original, text)
    text <- gsub("[\\h\\v]", "", text, perl = TRUE)
    magnitude <- grepl("\u5143|\u4e07|\u842c|\u4ebf|\u5104|\u767e|\u5343|\u5757|\u584a|\u4eba\u6c11\u5e01|RMB|CNY|\u00a5|\uffe5",
                       text, ignore.case = TRUE)
    invalid <- active[magnitude[index]]
    explicit <- grepl("[%\uff05]", text)
    rows <- active[!(magnitude | explicit)[index]]
  }
  reason <- rep("Ratio fields cannot contain monetary or magnitude units.", length(invalid))
  columns <- if (spec$parser[i] == "range") c("lower", "upper") else "value"
  underflow <- integer()
  if (scale_points) for (column in columns) {
    key <- paste0(field, "__", column)
    value <- result$cleaned[[key]][rows]
    converted <- value / 100
    underflow <- union(underflow, rows[is.finite(value) & value != 0 & converted == 0])
    result$cleaned[[key]][rows] <- converted
  }
  invalid <- c(invalid, underflow)
  if (!length(invalid)) return(result)
  reason <- c(reason, rep("Percentage-point conversion underflows a nonzero value.", length(underflow)))
  keys <- switch(spec$parser[i], number = "value", quantity = c("value", "qualifier"),
                 range = c("lower", "upper", "lower_inclusive", "upper_inclusive"))
  for (key in paste0(field, "__", keys)) result$cleaned[[key]][invalid] <- NA
  result$cleaned[[status]][invalid] <- "needs_review"
  ids <- if (is.null(id_column)) NA_character_ else as.character(raw[[id_column]][invalid])
  result$review <- rbind(result$review, data.frame(source_row = invalid, id = ids,
    field = field, raw = as.character(x[invalid]), reason = reason, stringsAsFactors = FALSE))
  result$summary$parsed[i] <- result$summary$parsed[i] - length(invalid)
  result$summary$failed[i] <- result$summary$failed[i] + length(invalid)
  for (key in unique(reason))
    result$reasons <- rbind(result$reasons, data.frame(field = field, reason = key,
      count = sum(reason == key), stringsAsFactors = FALSE))
  result
}


cn_default_markers <- function(n) rep(list(eval(formals(parse_cn_number)$na)), n)

cn_rules <- function(spec, missing = NULL, resolve = TRUE) {
  if (is.character(spec) && is.null(dim(spec)))
    spec <- data.frame(column = spec, stringsAsFactors = FALSE)
  if (!is.data.frame(spec) || !"column" %in% names(spec) || anyDuplicated(names(spec)))
    stop("Supply column names or a specification with a column field.", call. = FALSE)
  spec <- as.data.frame(spec)
  if (!"parser" %in% names(spec)) spec$parser <- rep("number", nrow(spec))
  if (!"unit" %in% names(spec)) spec$unit <- rep("auto", nrow(spec))
  if ("missing" %in% names(spec)) {
    if (!is.null(missing)) stop("Supply missing markers in only one place.", call. = FALSE)
    missing <- spec$missing
    spec$missing <- NULL
  }
  formats <- if ("format" %in% names(spec)) spec$format else rep("native", nrow(spec))
  spec$format <- NULL
  if (!setequal(names(spec),c('column','parser','unit')) ||
      ncol(spec)!=3L || nrow(spec)==0L ||
      any(!vapply(spec,function(column) is.character(column) && is.null(dim(column)),logical(1))) || anyNA(spec))
    stop('`spec` needs character columns column, parser and unit.',call.=FALSE)
  spec <- spec[,c('column','parser','unit'),drop=FALSE]
  rownames(spec) <- NULL
  if (any(!nzchar(spec$column)) || anyDuplicated(spec$column) ||
      any(!spec$parser %in% c('number','quantity','range')))
    stop('Configured columns must be unique and parsers must be number/quantity/range.',call.=FALSE)
  if (!is.character(formats) || !is.null(dim(formats)))
    stop("format must be a character column.", call. = FALSE)
  special <- formats != "native"
  invalid <- which(is.na(formats) | !formats %in% c("native", "ratio", "percent_points") |
                     (special & !spec$unit %in% c("", "auto")))
  if (length(invalid))
    stop("Invalid format or conflicting unit for ", spec$column[invalid[1L]], call. = FALSE)
  if (any(special)) {
    spec$format <- unname(formats)
    spec$unit[special] <- ""
  }
  auto <- spec$unit == "auto"
  if (resolve && any(auto))
    spec$unit[auto] <- vapply(spec$column[auto], cn_table_unit, character(1))
  if (is.null(missing)) return(spec)
  defaults <- eval(formals(parse_cn_number)$na)
  if (is.list(missing) && !is.null(names(missing))) {
    if (anyDuplicated(names(missing)) || !all(names(missing) %in% spec$column))
      stop("Named missing markers must match selected columns uniquely.", call. = FALSE)
    markers <- rep(list(defaults), nrow(spec))
    markers[match(names(missing), spec$column)] <- unname(missing)
    missing <- markers
  }
  if (!is.list(missing) || length(missing)!=nrow(spec) ||
      any(!vapply(missing,function(x) is.character(x) && is.null(dim(x)),logical(1))))
    stop('`missing` must contain one character marker vector per configured column.',call.=FALSE)
  spec$missing <- unname(missing)
  spec
}
