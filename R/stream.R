cn_stream_config <- function(spec, missing = NULL) {
  list(spec = cn_rules(spec, missing))
}

cn_saved_spec <- function(config) {
  spec <- config$spec
  # Schema 1 stored these separately from the three base columns.
  if (!is.null(config$formats)) spec$format <- config$formats
  if (!is.null(config$missing)) spec$missing <- config$missing
  cn_rules(spec)
}

cn_stream_batch <- function(raw, config, id_column = NULL, offset = 0) {
  result <- clean_cn_table(raw, config$spec, id_column, chunk_size = max(1L, nrow(raw)))
  if (nrow(result$review) > 1L)
    result$review <- result$review[order(result$review$source_row, result$review$field), , drop = FALSE]
  if (nrow(result$review) && ("format" %in% names(result$spec) || any(result$spec$unit == "%"))) {
    parts <- lapply(result$spec$column, function(field) {
      values <- result$review$reason[result$review$field == field]
      keys <- unique(values)
      data.frame(field = rep(field, length(keys)), reason = keys,
                 count = as.double(tabulate(match(values, keys), nbins = length(keys))),
                 stringsAsFactors = FALSE)
    })
    result$reasons <- do.call(rbind, parts)
  }
  rows <- if (nrow(raw)) seq.int(offset + 1, offset + nrow(raw)) else integer()
  result$cleaned$.source_row <- rows
  result$review$source_row <- rows[result$review$source_row]
  rownames(result$review) <- rownames(result$reasons) <- NULL
  result
}

# scan() drops explicitly quoted empty records in single-column files.
# Track physical lines inside quotes so only real blank lines are skipped.
cn_single_column <- function(connection, limit) {
  pieces <- list()
  count <- 0
  while (!limit || count < limit) {
    n <- if (limit) min(65536L, limit - count) else 65536L
    lines <- readLines(connection, n = n, warn = FALSE)
    if (!length(lines)) break
    if (any(grepl('"', lines, fixed = TRUE))) {
      quote_count <- function(x) nchar(x, "bytes") - nchar(gsub('"', "", x, fixed = TRUE), "bytes")
      inside <- cumsum(quote_count(lines)) %% 2L != 0
      if (inside[length(lines)]) {
        # One logical field can span thousands of physical lines. Grow
        # geometrically without consuming a record from the next batch.
        extra <- character(64L)
        used <- 0L
        repeat {
          line <- readLines(connection, n = 1L, warn = FALSE)
          if (!length(line)) stop("Unterminated field.", call. = FALSE)
          used <- used + 1L
          if (used > length(extra)) length(extra) <- 2 * length(extra)
          extra[used] <- line
          if (quote_count(line) %% 2L) break
        }
        lines <- c(lines, extra[seq_len(used)])
        inside <- c(inside, rep(TRUE, used - 1L), FALSE)
      }
      if (any(inside)) {
        ends <- which(!inside)
        starts <- c(1L, ends[-length(ends)] + 1L)
        for (j in which(starts != ends))
          lines[ends[j]] <- paste(lines[starts[j]:ends[j]], collapse = "\n")
        lines <- lines[ends]
      }
    }
    lines <- lines[nzchar(lines)]
    quoted <- startsWith(lines, '"')
    if (any(quoted)) {
      text <- lines[quoted]
      lines[quoted] <- gsub('""', '"', substring(text, 2L, nchar(text) - 1L), fixed = TRUE)
    }
    pieces[[length(pieces) + 1L]] <- lines
    count <- count + length(lines)
  }
  as.character(unlist(pieces, use.names = FALSE))
}

cn_stream_read <- function(connection, chunk_size, header = NULL, sep = ",") {
  # Structure and width were checked once before opening the text connection.
  # scan() avoids repeated inference and copying the first five records per batch.
  withCallingHandlers({
    first <- is.null(header)
    if (first) {
      line <- readLines(connection, n = 1L, warn = FALSE)
      while (length(line) && !nzchar(line))
        line <- readLines(connection, n = 1L, warn = FALSE)
      if (!length(line)) stop("Missing text file header.", call. = FALSE)
      pushBack(sub("^\ufeff", "", line), connection)
      header <- scan(connection, what = "", sep = sep, quote = '"', nlines = 1L,
                     quiet = TRUE, strip.white = TRUE, na.strings = character())
      if (!length(header)) stop("Missing text file header.", call. = FALSE)
    }
    columns <- if (length(header) == 1L) {
      list(cn_single_column(connection, chunk_size))
    } else scan(connection, what = rep(list(""), length(header)), sep = sep,
                    quote = '"', nmax = chunk_size, quiet = TRUE, na.strings = character(),
                    multi.line = FALSE, fill = FALSE)
    if (!first && !length(columns[[1L]])) return(NULL)
    names(columns) <- header
    structure(columns, class = "data.frame", row.names = .set_row_names(length(columns[[1L]])))
  }, warning = function(w) stop(conditionMessage(w), call. = FALSE))
}

cn_stream_add_reasons <- function(current,added,fields) {
  parts <- lapply(fields,function(field) {
    a <- current[current$field==field,,drop=FALSE]
    b <- added[added$field==field,,drop=FALSE]
    keys <- unique(c(a$reason,b$reason))
    count <- numeric(length(keys))
    count[match(a$reason,keys)] <- a$count
    count[match(b$reason,keys)] <- count[match(b$reason,keys)] + b$count
    data.frame(field=rep(field,length(keys)),reason=keys,count=count,stringsAsFactors=FALSE)
  })
  result <- do.call(rbind,parts)
  rownames(result) <- NULL
  result
}

cn_stream_save <- function(value, path, compress = FALSE) {
  pending <- paste0(path,'.pending')
  saveRDS(value, pending, compress = compress)
  if (file.exists(path) || !file.rename(pending,path))
    stop('Checkpoint publication failed.',call.=FALSE)
}

cn_stream_hash <- function(path) {
  hash <- unname(tools::md5sum(path))
  if (length(hash) != 1L || is.na(hash))
    stop("Cannot compute checksum for ", basename(path), call. = FALSE)
  hash
}

cn_stream_checkpoint <- function(state,path) {
  if (file.exists(paste0(path,'.commit')))
    stop('A committed checkpoint already exists.',call.=FALSE)
  for (file in c(path,paste0(path,'.pending'),paste0(path,'.commit.pending')))
    if (file.exists(file)) unlink(file)
  cn_stream_save(state,path)
  cn_stream_save(list(md5=cn_stream_hash(path)),paste0(path,'.commit'))
}

#' Stream a CSV to a resumable cleaning directory
#'
#' @param input Path to a local comma-separated file with a header.
#' @param spec Column names or a [cn_spec()] data frame. Optional additional
#'   fields are a list column `missing` of per-field markers and a character
#'   `format` column (native, ratio or percent_points). Use an empty unit for
#'   ratio and percent_points. Ratios retain bare values. Percentage points
#'   scale bare values by 0.01. Both reject monetary and magnitude tokens.
#' @param output_dir New output directory, or the original path for resuming.
#' @param id_column Optional identifier copied to review records.
#' @param chunk_size Positive number of logical records per batch.
#' @param encoding Input encoding: UTF-8, GB18030 or latin1.
#' @param resume Verify and resume a partial job or verify a completed one.
#' @param missing Optional markers as in [cn_spec()]. Supply them once.
#' @param compress Use gzip compression for batch RDS files to trade CPU for
#'   reduced disk use. The default is FALSE. Resume with the same setting.
#' @param progress Optional function receiving a list of stage, rows and chunks.
#'   Parsing events follow committed checkpoints. Callback errors release the lock.
#' @param max_chunks Maximum new batches in this call. Defaults to unlimited.
#' @details Output includes cleaned.csv, review.csv, summary.csv, reasons.csv,
#'   exact RDS batches and manifest.rds. CSV text can round floating point
#'   values. Review records are ordered by source position then field.
#'   Resume checks file identity, package version and configuration and
#'   rescans committed records. A forced termination may leave a .lock
#'   directory. Check owner.txt and confirm the process ended before removal.
#'   Use only trusted local job directories. Keep input files stable.
#' @return Invisibly a list with status, rows, summary and reasons. Completed
#'   jobs include the file inventory, checksums and configuration. Paused jobs
#'   store intermediate data in the sibling directory ending in .work.
#' @examples
#' input <- tempfile(fileext = ".csv")
#' writeLines(c("id,amount", "001,3", "002,bad"), input)
#' target <- tempfile()
#' job <- clean_cn_csv_stream(input, "amount", target, id_column = "id")
#' job$summary
#' cn_stream_verify(target)
#' collect_cn_stream(target)$review
#' unlink(c(input, target), recursive = TRUE)
#' @importFrom utils write.table
#' @export
clean_cn_csv_stream <- function(input,spec,output_dir,id_column=NULL,chunk_size=10000L,
                               encoding='UTF-8',resume=FALSE,max_chunks=Inf,
                               missing = NULL, progress = NULL, compress = FALSE) {
  if (!is.logical(compress) || length(compress) != 1L || !is.null(dim(compress)) || is.na(compress))
    stop("compress must be TRUE or FALSE.", call. = FALSE)
  if (!is.null(progress) && !is.function(progress))
    stop("progress must be NULL or a function.", call. = FALSE)
  notify <- function(stage, rows, chunks) {
    if (!is.null(progress)) progress(list(stage = stage, rows = rows, chunks = chunks))
  }
  scalar_text <- function(x) is.character(x) && length(x)==1L &&
    is.null(dim(x)) && !is.na(x) && nzchar(x)
  if (!scalar_text(input) || !file.exists(input) || dir.exists(input) || !scalar_text(output_dir))
    stop('Supply an existing input file and an output directory path.',call.=FALSE)
  if (!is.numeric(chunk_size) || is.object(chunk_size) || length(chunk_size)!=1L ||
      !is.null(dim(chunk_size)) || is.na(chunk_size) || !is.finite(chunk_size) ||
      chunk_size<1 || chunk_size!=trunc(chunk_size) || chunk_size>.Machine$integer.max)
    stop('chunk_size must be a positive representable integer.',call.=FALSE)
  if (!scalar_text(encoding) || !encoding %in% c('UTF-8','GB18030','latin1') ||
      !is.logical(resume) || length(resume)!=1L || !is.null(dim(resume)) || is.na(resume) ||
      !is.numeric(max_chunks) || is.object(max_chunks) || !is.null(dim(max_chunks)) ||
      length(max_chunks)!=1L || is.na(max_chunks) ||
      max_chunks<1 || max_chunks!=trunc(max_chunks))
    stop('Invalid encoding, resume flag or max_chunks.',call.=FALSE)
  input <- normalizePath(input,mustWork=TRUE)
  config <- cn_stream_config(spec, missing)
  input_md5 <- cn_stream_hash(input)
  input_bytes <- unname(file.info(input)$size)
  records <- cn_check_quotes(input, encoding = encoding)
  connection <- file(input,open='rt',encoding=encoding)
  on.exit(close(connection),add=TRUE)
  first <- cn_stream_read(connection,chunk_size)
  empty <- cn_stream_batch(first[integer(),,drop=FALSE],config,id_column)
  parent <- dirname(output_dir)
  dir.create(parent,recursive=TRUE,showWarnings=FALSE)
  if (!dir.exists(parent)) stop('Output parent cannot be created.',call.=FALSE)
  target <- file.path(normalizePath(parent,mustWork=TRUE),basename(output_dir))
  work <- paste0(target,'.work')
  lock <- paste0(target,'.lock')
  if (!dir.create(lock,showWarnings=FALSE))
    stop('This output is locked by another run; inspect the owning process before removing a stale lock.',call.=FALSE)
  on.exit(unlink(lock,recursive=TRUE),add=TRUE)
  writeLines(c(paste('pid',Sys.getpid()),paste('host',Sys.info()[['nodename']])),file.path(lock,'owner.txt'))
  runtime <- list(R=R.version.string,platform=R.version$platform,OS=Sys.info()[['sysname']])
  signature <- list(input=input,input_bytes=input_bytes,
    input_md5=input_md5,config=config,
    id_column=id_column,chunk_size=as.double(chunk_size),encoding=encoding,header=names(first),
    package_version=as.character(utils::packageVersion('cncleanr')),
    workflow_version=2L, compress=compress)
  if (file.exists(target)) {
    if (!resume || !file.exists(file.path(target,'manifest.rds')))
      stop('Output already exists.',call.=FALSE)
    manifest <- readRDS(file.path(target,'manifest.rds'))
    if (!identical(manifest$signature,signature)) stop('Completed run identity differs.',call.=FALSE)
    cn_stream_verify(target,manifest)
    return(invisible(manifest))
  }
  if (dir.exists(work)) {
    if (!resume) stop('A partial run exists; use resume=TRUE to verify and continue.',call.=FALSE)
    job <- readRDS(file.path(work,'job.rds'))
    if (!identical(job$schema,1L)) stop('Unsupported local job schema.',call.=FALSE)
    if (!identical(job$signature,signature)) stop('Input, configuration or version changed since the checkpoint.',call.=FALSE)
    if (file.exists(file.path(work,'manifest.rds'))) {
      manifest <- readRDS(file.path(work,'manifest.rds'))
      cn_stream_verify(work,manifest)
      if (!file.rename(work,target)) stop('Completed directory could not be published.',call.=FALSE)
      return(invisible(manifest))
    }
  } else {
    if (!dir.create(work, showWarnings = FALSE)) stop("Cannot create working directory.", call. = FALSE)
    on.exit(if(dir.exists(work) && !file.exists(file.path(work,'checkpoint-00000000.rds.commit')))
      unlink(work,recursive=TRUE),add=TRUE,after=FALSE)
    dir.create(file.path(work,'chunks'))
    job <- list(schema=1L,signature=signature,runtime=runtime,started=as.character(Sys.time()))
    cn_stream_save(job,file.path(work,'job.rds'))
    state <- list(rows=0,chunks=0,review_records=0,summary=empty$summary,reasons=empty$reasons)
    cn_stream_checkpoint(state,file.path(work,'checkpoint-00000000.rds'))
  }
  checkpoints <- list.files(work,pattern='^checkpoint-[0-9]+[.]rds[.]commit$',full.names=TRUE)
  if (!length(checkpoints)) stop('No committed checkpoint is available.',call.=FALSE)
  index <- as.double(sub('^checkpoint-([0-9]+)[.]rds[.]commit$','\\1',basename(checkpoints)))
  commit_file <- checkpoints[which.max(index)]
  checkpoint_file <- sub('[.]commit$','',commit_file)
  if (!identical(cn_stream_hash(checkpoint_file),readRDS(commit_file)$md5))
    stop('Checkpoint checksum verification failed.',call.=FALSE)
  state <- readRDS(checkpoint_file)
  if (!identical(as.double(state$chunks), max(index)))
    stop("Checkpoint index mismatch.", call. = FALSE)
  committed <- 0
  for (i in seq_len(state$chunks)) {
    part <- file.path(work,'chunks',sprintf('part-%08d.rds',i))
    receipt <- readRDS(paste0(part,'.receipt'))
    if (!identical(cn_stream_hash(part),receipt$md5))
      stop('A committed chunk failed its checksum.',call.=FALSE)
    if (!is.numeric(receipt$rows) || length(receipt$rows) != 1L ||
        !is.finite(receipt$rows) || receipt$rows < 0 || receipt$rows > chunk_size ||
        receipt$rows != trunc(receipt$rows) || (i < state$chunks && receipt$rows != chunk_size))
      stop("Invalid committed chunk row count.", call. = FALSE)
    committed <- committed + receipt$rows
  }
  if (committed != state$rows) stop("Checkpoint row count mismatch.", call. = FALSE)
  remaining <- state$rows
  batch <- first
  newly_written <- 0
  repeat {
    if (is.null(batch)) break
    if (remaining>0) {
      if (!nrow(batch) || nrow(batch)>remaining) stop('Checkpoint is not at a record boundary.',call.=FALSE)
      remaining <- remaining-nrow(batch)
    } else {
      if (!nrow(batch) && state$chunks>0) break
      if (newly_written>=max_chunks)
        return(invisible(list(status='paused',work=work,rows=state$rows,
                              summary=state$summary,reasons=state$reasons)))
      result <- cn_stream_batch(batch,config,id_column,offset=state$rows)
      part <- file.path(work,'chunks',sprintf('part-%08d.rds',state$chunks+1))
      # These paths are generated inside this job's verified working directory.
      for (file in c(part,paste0(part,'.pending'),paste0(part,'.receipt'),paste0(part,'.receipt.pending')))
        if (file.exists(file)) unlink(file)
      if (compress) cn_stream_save(result, part, compress = TRUE) else cn_stream_save(result, part)
      cn_stream_save(list(md5=cn_stream_hash(part),rows=nrow(batch)),paste0(part,'.receipt'))
      state$review_records <- state$review_records + length(unique(result$review$source_row))
      state$rows <- state$rows+nrow(batch)
      state$chunks <- state$chunks+1
      columns <- c('total','parsed','missing','failed')
      state$summary[columns] <- state$summary[columns]+result$summary[columns]
      state$reasons <- cn_stream_add_reasons(state$reasons,result$reasons,config$spec$column)
      checkpoint <- file.path(work,sprintf('checkpoint-%08d.rds',state$chunks))
      cn_stream_checkpoint(state,checkpoint)
      notify("parsed", state$rows, state$chunks)
      newly_written <- newly_written+1
    }
    batch <- cn_stream_read(connection,chunk_size,header=names(first))
  }
  if (remaining>0 || state$rows != records - 1)
    stop('Input changed or ended before the checkpoint boundary.',call.=FALSE)
  notify("export", state$rows, state$chunks)
  chunk_hashes <- character(state$chunks)
  cleaned_file <- file.path(work,'cleaned.csv')
  review_file <- file.path(work,'review.csv')
  clean_connection <- file(cleaned_file,'wt',encoding='UTF-8')
  on.exit(tryCatch(close(clean_connection),error=function(e) NULL),add=TRUE,after=FALSE)
  review_connection <- file(review_file,'wt',encoding='UTF-8')
  on.exit(tryCatch(close(review_connection),error=function(e) NULL),add=TRUE,after=FALSE)
  tryCatch({
    for (i in seq_len(state$chunks)) {
      part <- file.path(work, 'chunks', sprintf('part-%08d.rds', i))
      chunk_hashes[i] <- cn_stream_hash(part)
      if (!identical(chunk_hashes[i], readRDS(paste0(part, '.receipt'))$md5))
        stop("Committed chunk checksum mismatch at batch ", i, call. = FALSE)
      result <- readRDS(part)
      for (name in c('cleaned','review'))
        write.table(result[[name]],if(name=='cleaned') clean_connection else review_connection,
          sep=',',qmethod='double',row.names=FALSE,col.names=i==1L,na='')
    }
  },finally={close(clean_connection);close(review_connection)})
  utils::write.csv(state$summary,file.path(work,'summary.csv'),row.names=FALSE,fileEncoding='UTF-8')
  utils::write.csv(state$reasons,file.path(work,'reasons.csv'),row.names=FALSE,fileEncoding='UTF-8')
  chunk_files <- file.path(work, "chunks", sprintf("part-%08d.rds", seq_len(state$chunks)))
  files <- c(cleaned_file,review_file,file.path(work,c('summary.csv','reasons.csv')),chunk_files)
  relative <- c('cleaned.csv','review.csv','summary.csv','reasons.csv',file.path('chunks',basename(chunk_files)))
  manifest <- list(schema=1L,status='completed',signature=signature,started=job$started,
    runtime=list(started=job$runtime,finished=runtime),
    finished=as.character(Sys.time()),rows=state$rows,chunks=state$chunks,
    review_records=state$review_records,summary=state$summary,reasons=state$reasons,
    files=data.frame(path=relative,bytes=unname(file.info(files)$size),
      md5=c(unname(tools::md5sum(files[1:4])), chunk_hashes),stringsAsFactors=FALSE))
  pending <- file.path(work,'manifest.rds.pending')
  if (file.exists(pending)) unlink(pending)
  if (anyNA(manifest$files$md5)) stop("Could not verify output files.", call. = FALSE)
  if (!identical(signature$input_md5, cn_stream_hash(input)))
    stop("Input changed before publication.", call. = FALSE)
  cn_manifest_counts(manifest)
  cn_stream_save(manifest,file.path(work,'manifest.rds'))
  if (!file.rename(work,target)) stop('Completed directory could not be published.',call.=FALSE)
  invisible(manifest)
}

#' Verify a completed streaming job
#'
#' @param directory Trusted local output directory.
#' @param manifest Completed job object, read from disk by default.
#' @param deep Also validate each batch and its global record positions
#'   and aggregate counts, using one batch at a time.
#' @return Invisibly TRUE if the metadata and listed files pass verification.
#' @seealso [clean_cn_csv_stream()]
#' @export
cn_stream_verify <- function(directory, manifest = readRDS(file.path(directory, "manifest.rds")),
                             deep = FALSE) {
  if (!is.list(manifest) || !identical(manifest$schema,1L) || !identical(manifest$status,'completed') || !is.data.frame(manifest$files) ||
      any(grepl('(^[/\\\\]|[.][.]|:)',manifest$files$path)))
    stop('Invalid local run manifest.',call.=FALSE)
  n <- manifest$chunks
  files <- manifest$files
  if (!is.numeric(n) || length(n) != 1L || !is.finite(n) || n < 1 ||
      n != nrow(files) - 4L || !all(c("path", "bytes", "md5") %in% names(files)))
    stop("Incomplete stream inventory.", call. = FALSE)
  expected <- c("cleaned.csv", "review.csv", "summary.csv", "reasons.csv",
                file.path("chunks", sprintf("part-%08d.rds", seq_len(n))))
  if (!identical(files$path, expected)) stop("Invalid stream file list.", call. = FALSE)
  if (!is.logical(deep) || length(deep) != 1L || is.na(deep))
    stop("deep must be TRUE or FALSE.", call. = FALSE)
  cn_manifest_counts(manifest)
  if (!identical(manifest, readRDS(file.path(directory, "manifest.rds"))))
    stop("Supplied metadata differs from the saved manifest.", call. = FALSE)
  if (identical(manifest$signature$workflow_version, 2L)) {
    checkpoint <- file.path(directory, sprintf("checkpoint-%08d.rds", n))
    if (!identical(cn_stream_hash(checkpoint), readRDS(paste0(checkpoint, ".commit"))$md5))
      stop("Final checkpoint checksum mismatch.", call. = FALSE)
    state <- readRDS(checkpoint)
    if (!all(vapply(names(state), function(key) identical(state[[key]], manifest[[key]]), logical(1))) ||
        !identical(readRDS(file.path(directory, "job.rds"))$signature, manifest$signature))
      stop("Final checkpoint and stream metadata disagree.", call. = FALSE)
  }
  paths <- file.path(directory, files$path)
  if (!identical(unname(file.size(paths)), files$bytes))
    stop("Output checksum verification failed.", call. = FALSE)
  hashes <- unname(tools::md5sum(paths))
  if (anyNA(hashes) || !identical(hashes,manifest$files$md5))
    stop('Output checksum verification failed.',call.=FALSE)
  if (deep) cn_verify_batches(directory, manifest)
  invisible(TRUE)
}

#' Read a completed stream into memory
#'
#' @param output_dir Trusted local output from [clean_cn_csv_stream()].
#' @return A [clean_cn_table()] style list with all rows. This requires
#'   memory for the complete result. For large jobs use [walk_cn_stream()].
#' @export
collect_cn_stream <- function(output_dir) {
  manifest <- readRDS(file.path(output_dir,'manifest.rds'))
  cn_stream_verify(output_dir,manifest)
  chunks <- lapply(seq_len(manifest$chunks),function(i)
    readRDS(file.path(output_dir,'chunks',sprintf('part-%08d.rds',i))))
  cleaned <- do.call(rbind,lapply(chunks,`[[`,'cleaned'))
  review <- do.call(rbind,lapply(chunks,`[[`,'review'))
  rownames(cleaned) <- rownames(review) <- NULL
  list(cleaned=cleaned,review=review,summary=manifest$summary,reasons=manifest$reasons,
       spec=cn_saved_spec(manifest$signature$config))
}

#' Process verified batches without loading the complete table
#'
#' @param output_dir Trusted local output from [clean_cn_csv_stream()].
#' @param fun Function called with one batch and its one-based batch index.
#'   Source positions in the batch are global. The return value is discarded.
#' @param ... Extra arguments passed to fun.
#' @return Invisibly the verified manifest. Verification precedes callbacks.
#' @examples
#' path <- tempfile(fileext = ".csv")
#' writeLines(c("a", "1", "2"), path)
#' out <- tempfile()
#' clean_cn_csv_stream(path, "a", out, chunk_size = 1)
#' walk_cn_stream(out, function(batch, i) print(batch$cleaned$a__value))
#' unlink(c(path, out), recursive = TRUE)
#' @export
walk_cn_stream <- function(output_dir, fun, ...) {
  fun <- match.fun(fun)
  manifest <- readRDS(file.path(output_dir, "manifest.rds"))
  cn_stream_verify(output_dir, manifest)
  for (i in seq_len(manifest$chunks)) {
    path <- file.path(output_dir, "chunks", sprintf("part-%08d.rds", i))
    batch <- readRDS(path)
    if (is.null(manifest$signature$workflow_version) || manifest$signature$workflow_version < 2L)
      batch$spec <- cn_saved_spec(manifest$signature$config)
    fun(batch, i, ...)
  }
  invisible(manifest)
}

cn_manifest_counts <- function(job) {
  invalid <- function() stop("Inconsistent stream metadata.", call. = FALSE)
  fields <- job$summary
  reasons <- job$reasons
  keys <- c("total", "parsed", "missing", "failed")
  valid <- function(x) is.numeric(x) && all(is.finite(x) & x >= 0 & x == trunc(x))
  if (!cn_valid_summary(fields, job$signature$config$spec, reasons) ||
      !identical(job$status, "completed") || !identical(job$schema, 1L) ||
      !valid(job$rows) || length(job$rows) != 1L || !is.data.frame(fields) ||
      !nrow(fields) || !all(keys %in% names(fields)) ||
      !all(vapply(fields[keys], valid, logical(1))) ||
      !identical(fields$field, job$signature$config$spec$column) ||
      anyDuplicated(fields$field) || any(fields$total != job$rows) ||
      any(fields$parsed + fields$missing + fields$failed != job$rows) ||
      !is.data.frame(reasons) || !valid(reasons$count) ||
      !all(reasons$field %in% fields$field) || anyNA(reasons$reason)) invalid()
  failures <- vapply(fields$field, function(field)
    sum(reasons$count[reasons$field == field]), numeric(1))
  if (any(failures != fields$failed)) invalid()
  affected <- job$review_records
  if (!is.null(affected) && (!valid(affected) || length(affected) != 1L ||
      affected < max(failures) || affected > min(job$rows, sum(failures)))) invalid()
  invisible(TRUE)
}

cn_verify_batches <- function(directory, manifest) {
  for (key in c("summary", "reasons")) {
    csv <- utils::read.csv(file.path(directory, paste0(key, ".csv")), colClasses = "character",
                          check.names = FALSE, na.strings = character(), fileEncoding = "UTF-8")
    expected <- manifest[[key]]
    if (!identical(names(csv), names(expected)) || nrow(csv) != nrow(expected) ||
        !all(vapply(names(csv), function(name) {
          if (is.numeric(expected[[name]]))
            identical(as.double(csv[[name]]), as.double(expected[[name]]))
          else identical(csv[[name]], expected[[name]])
        }, logical(1)))) stop("CSV summary disagrees with stream metadata.", call. = FALSE)
  }
  records <- affected <- 0
  keys <- c("total", "parsed", "missing", "failed")
  totals <- manifest$summary[keys] * 0
  reasons <- manifest$reasons[FALSE, , drop = FALSE]
  for (i in seq_len(manifest$chunks)) {
    batch <- readRDS(file.path(directory, "chunks", sprintf("part-%08d.rds", i)))
    result <- cn_audit(batch, top = 0)
    n <- result$overall$records
    if (!identical(as.double(batch$cleaned$.source_row), as.double(records + seq_len(n))) ||
        !identical(batch$summary$field, manifest$summary$field) ||
        !identical(batch$summary$parser, manifest$summary$parser) ||
        !identical(batch$summary$unit, manifest$summary$unit) ||
        (identical(manifest$signature$workflow_version, 2L) &&
         !identical(batch$spec, manifest$signature$config$spec)))
      stop("Invalid record positions or fields in chunk ", i, call. = FALSE)
    if (nrow(batch$reasons))
      reasons <- cn_stream_add_reasons(reasons, batch$reasons, manifest$summary$field)
    totals <- totals + batch$summary[keys]
    affected <- affected + result$overall$review_records
    records <- records + n
  }
  if (!identical(reasons$field, manifest$reasons$field) ||
      !identical(reasons$reason, manifest$reasons$reason) ||
      !identical(as.double(reasons$count), as.double(manifest$reasons$count)))
    stop("Chunk reasons disagree with stream metadata.", call. = FALSE)
  if (records != manifest$rows || any(totals != manifest$summary[keys]) ||
      (!is.null(manifest$review_records) && affected != manifest$review_records))
    stop("Chunk totals disagree with stream metadata.", call. = FALSE)
  invisible(TRUE)
}
