# Source from the checkout root. Run manifests/configurations are local RDS files.
source('docs/table-cleaning.R',local=TRUE,encoding='UTF-8')

cn_stream_config <- function(spec) {
  if (!is.data.frame(spec) || !all(c('column','parser','unit') %in% names(spec)) ||
      anyDuplicated(names(spec)) ||
      any(!names(spec) %in% c('column','parser','unit','format','missing')))
    stop('Configuration requires column/parser/unit and optional format/missing columns.',call.=FALSE)
  base <- spec[,c('column','parser','unit'),drop=FALSE]
  rownames(base) <- NULL
  if (!nrow(base) || any(!vapply(base,function(x) is.character(x) && is.null(dim(x)),logical(1))))
    stop('column/parser/unit must be nonempty character columns.',call.=FALSE)
  for (name in names(base)) {
    missing_value <- which(is.na(base[[name]]))
    if(length(missing_value))
      stop(paste0('Missing ',name,' in configuration row ',missing_value[1L],'.'),call.=FALSE)
  }
  formats <- if('format' %in% names(spec)) spec$format else rep('native',nrow(spec))
  if (!is.character(formats) || !is.null(dim(formats)))
    stop('format must be a character column.',call.=FALSE)
  invalid <- which(is.na(formats) | !formats %in% c('native','ratio','percent_points') |
                   (formats!='native' & base$unit!=''))
  if(length(invalid))
    stop(paste0('Configuration for column "',base$column[invalid[1L]],
      '": format must be native/ratio/percent_points, with an empty unit for ratio formats.'),call.=FALSE)
  missing <- if('missing' %in% names(spec)) spec$missing else
    rep(list(eval(formals(cncleanr::parse_cn_number)$na)),nrow(spec))
  list(spec=base,formats=unname(formats),missing=unname(missing))
}

cn_stream_batch <- function(raw,config,id_column=NULL,offset=0) {
  result <- clean_cn_table(raw,config$spec,id_column,
                          chunk_size=max(1L,nrow(raw)),missing=config$missing)
  for (i in seq_len(nrow(config$spec))) {
    format <- config$formats[i]
    if (format=='native') next
    field <- config$spec$column[i]
    status_name <- paste0(field,'__status')
    active <- which(result$cleaned[[status_name]]=='parsed')
    compact <- gsub('[[:space:]\u00a0\u202f\u3000]','',raw[[field]],perl=TRUE)
    monetary <- grepl('元|万|萬|亿|億|百|千|块|塊|人民币|RMB|CNY|¥|￥',compact,ignore.case=TRUE)
    invalid <- active[monetary[active]]
    reason <- rep('Ratio fields cannot contain monetary or magnitude units.',length(invalid))
    columns <- if(config$spec$parser[i]=='range') c('lower','upper') else 'value'
    if (format=='percent_points') {
      scaled <- setdiff(active[!grepl('[%％]',raw[[field]][active])],invalid)
      underflow <- integer()
      for (column in columns) {
        name <- paste0(field,'__',column)
        value <- result$cleaned[[name]][scaled]
        converted <- value/100
        underflow <- union(underflow,scaled[is.finite(value) & value!=0 & converted==0])
        result$cleaned[[name]][scaled] <- converted
      }
      invalid <- c(invalid,underflow)
      reason <- c(reason,rep('Percentage-point conversion underflows a nonzero value.',length(underflow)))
    }
    if (length(invalid)) {
      output_columns <- switch(config$spec$parser[i],number='value',
        quantity=c('value','qualifier'),range=c('lower','upper','lower_inclusive','upper_inclusive'))
      generated <- paste0(field,'__',output_columns)
      for (name in setdiff(generated,status_name)) result$cleaned[[name]][invalid] <- NA
      result$cleaned[[status_name]][invalid] <- 'needs_review'
      result$review <- rbind(result$review,data.frame(source_row=invalid,
        id=if(is.null(id_column)) rep(NA_character_,length(invalid)) else raw[[id_column]][invalid],
        field=rep(field,length(invalid)),raw=raw[[field]][invalid],reason=reason,stringsAsFactors=FALSE))
    }
  }
  # Business transformations have their own status accounting after core parsing.
  for (i in seq_len(nrow(config$spec))) {
    status <- result$cleaned[[paste0(config$spec$column[i],'__status')]]
    result$summary[i,c('total','parsed','missing','failed')] <-
      list(length(status),sum(status=='parsed'),sum(status=='missing'),sum(status=='needs_review'))
  }
  result$review <- result$review[order(result$review$source_row,result$review$field),,drop=FALSE]
  parts <- lapply(config$spec$column,function(field) {
    values <- result$review$reason[result$review$field==field]
    keys <- unique(values)
    data.frame(field=rep(field,length(keys)),reason=keys,
      count=as.double(tabulate(match(values,keys),nbins=length(keys))),stringsAsFactors=FALSE)
  })
  result$reasons <- do.call(rbind,parts)
  rows <- if(nrow(raw)) seq.int(offset+1,offset+nrow(raw)) else integer()
  result$cleaned$.source_row <- rows
  result$review$source_row <- rows[result$review$source_row]
  rownames(result$review) <- rownames(result$reasons) <- NULL
  result
}

cn_stream_read <- function(connection,chunk_size,header=NULL) {
  withCallingHandlers({
    if (!is.null(header)) {
      peek <- readLines(connection,n=1L,warn=FALSE)
      while (length(peek) && identical(peek,''))
        peek <- readLines(connection,n=1L,warn=FALSE)
      if (!length(peek)) return(NULL)
      pushBack(peek,connection)
    }
    arguments <- list(file=connection,header=is.null(header),nrows=chunk_size,
      colClasses='character',na.strings=character(),fill=FALSE,
      check.names=FALSE,stringsAsFactors=FALSE)
    if (!is.null(header)) arguments$col.names <- header
    value <- do.call(utils::read.csv,arguments)
    if (.row_names_info(value,1L)>0L)
      stop('CSV fields do not match the header.',call.=FALSE)
    value
  },warning=function(w) {
    if (grepl('incomplete final line',conditionMessage(w),fixed=TRUE)) invokeRestart('muffleWarning')
    else stop(conditionMessage(w),call.=FALSE)
  })
}

cn_stream_check_quotes <- function(input) {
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

cn_stream_save <- function(value,path) {
  pending <- paste0(path,'.pending')
  saveRDS(value,pending,compress=FALSE)
  if (file.exists(path) || !file.rename(pending,path))
    stop('Checkpoint publication failed.',call.=FALSE)
}

cn_stream_checkpoint <- function(state,path) {
  if (file.exists(paste0(path,'.commit')))
    stop('A committed checkpoint already exists.',call.=FALSE)
  for (file in c(path,paste0(path,'.pending'),paste0(path,'.commit.pending')))
    if (file.exists(file)) unlink(file)
  cn_stream_save(state,path)
  cn_stream_save(list(md5=unname(tools::md5sum(path))),paste0(path,'.commit'))
}

clean_cn_csv_stream <- function(input,spec,output_dir,id_column=NULL,chunk_size=10000L,
                               encoding='UTF-8',resume=FALSE,max_chunks=Inf) {
  scalar_text <- function(x) is.character(x) && length(x)==1L &&
    is.null(dim(x)) && !is.na(x) && nzchar(x)
  if (!scalar_text(input) || !file.exists(input) || dir.exists(input) || !scalar_text(output_dir))
    stop('Supply an existing input file and an output directory path.',call.=FALSE)
  if (!is.numeric(chunk_size) || is.object(chunk_size) || length(chunk_size)!=1L ||
      !is.null(dim(chunk_size)) || is.na(chunk_size) || !is.finite(chunk_size) ||
      chunk_size<1 || chunk_size!=trunc(chunk_size) || chunk_size>.Machine$integer.max)
    stop('chunk_size must be a positive representable integer.',call.=FALSE)
  if (!scalar_text(encoding) || !encoding %in% c('UTF-8','GB18030','latin1') ||
      !is.logical(resume) || length(resume)!=1L || is.na(resume) ||
      !is.numeric(max_chunks) || is.object(max_chunks) || !is.null(dim(max_chunks)) ||
      length(max_chunks)!=1L || is.na(max_chunks) ||
      max_chunks<1 || max_chunks!=trunc(max_chunks))
    stop('Invalid encoding, resume flag or max_chunks.',call.=FALSE)
  input <- normalizePath(input,mustWork=TRUE)
  config <- cn_stream_config(spec)
  input_md5 <- unname(tools::md5sum(input))
  input_bytes <- unname(file.info(input)$size)
  cn_stream_check_quotes(input)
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
    tool_md5=unname(tools::md5sum(c('docs/stream-cleaning.R','docs/table-cleaning.R'))))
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
    dir.create(work)
    on.exit(if(dir.exists(work) && !file.exists(file.path(work,'checkpoint-00000000.rds.commit')))
      unlink(work,recursive=TRUE),add=TRUE,after=FALSE)
    dir.create(file.path(work,'chunks'))
    job <- list(schema=1L,signature=signature,runtime=runtime,started=as.character(Sys.time()))
    cn_stream_save(job,file.path(work,'job.rds'))
    state <- list(rows=0,chunks=0,summary=empty$summary,reasons=empty$reasons)
    cn_stream_checkpoint(state,file.path(work,'checkpoint-00000000.rds'))
  }
  checkpoints <- list.files(work,pattern='^checkpoint-[0-9]+[.]rds[.]commit$',full.names=TRUE)
  if (!length(checkpoints)) stop('No committed checkpoint is available.',call.=FALSE)
  index <- as.double(sub('^checkpoint-([0-9]+)[.]rds[.]commit$','\\1',basename(checkpoints)))
  commit_file <- checkpoints[which.max(index)]
  checkpoint_file <- sub('[.]commit$','',commit_file)
  if (!identical(unname(tools::md5sum(checkpoint_file)),readRDS(commit_file)$md5))
    stop('Checkpoint checksum verification failed.',call.=FALSE)
  state <- readRDS(checkpoint_file)
  for (i in seq_len(state$chunks)) {
    part <- file.path(work,'chunks',sprintf('part-%08d.rds',i))
    receipt <- readRDS(paste0(part,'.receipt'))
    if (!identical(unname(tools::md5sum(part)),receipt$md5))
      stop('A committed chunk failed its checksum.',call.=FALSE)
  }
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
      cn_stream_save(result,part)
      cn_stream_save(list(md5=unname(tools::md5sum(part)),rows=nrow(batch)),paste0(part,'.receipt'))
      state$rows <- state$rows+nrow(batch)
      state$chunks <- state$chunks+1
      columns <- c('total','parsed','missing','failed')
      state$summary[columns] <- state$summary[columns]+result$summary[columns]
      state$reasons <- cn_stream_add_reasons(state$reasons,result$reasons,config$spec$column)
      checkpoint <- file.path(work,sprintf('checkpoint-%08d.rds',state$chunks))
      cn_stream_checkpoint(state,checkpoint)
      newly_written <- newly_written+1
    }
    batch <- cn_stream_read(connection,chunk_size,header=names(first))
  }
  if (remaining>0 || !identical(signature$input_md5,unname(tools::md5sum(input))))
    stop('Input changed or ended before the checkpoint boundary.',call.=FALSE)
  cleaned_file <- file.path(work,'cleaned.csv')
  review_file <- file.path(work,'review.csv')
  clean_connection <- file(cleaned_file,'wt',encoding='UTF-8')
  on.exit(tryCatch(close(clean_connection),error=function(e) NULL),add=TRUE,after=FALSE)
  review_connection <- file(review_file,'wt',encoding='UTF-8')
  on.exit(tryCatch(close(review_connection),error=function(e) NULL),add=TRUE,after=FALSE)
  tryCatch({
    for (i in seq_len(state$chunks)) {
      result <- readRDS(file.path(work,'chunks',sprintf('part-%08d.rds',i)))
      for (name in c('cleaned','review'))
        write.table(result[[name]],if(name=='cleaned') clean_connection else review_connection,
          sep=',',qmethod='double',row.names=FALSE,col.names=i==1L,na='')
    }
  },finally={close(clean_connection);close(review_connection)})
  write.csv(state$summary,file.path(work,'summary.csv'),row.names=FALSE,fileEncoding='UTF-8')
  write.csv(state$reasons,file.path(work,'reasons.csv'),row.names=FALSE,fileEncoding='UTF-8')
  chunk_files <- list.files(file.path(work,'chunks'),pattern='[.]rds$',full.names=TRUE)
  files <- c(cleaned_file,review_file,file.path(work,c('summary.csv','reasons.csv')),chunk_files)
  relative <- c('cleaned.csv','review.csv','summary.csv','reasons.csv',file.path('chunks',basename(chunk_files)))
  manifest <- list(schema=1L,status='completed',signature=signature,started=job$started,
    runtime=list(started=job$runtime,finished=runtime),
    finished=as.character(Sys.time()),rows=state$rows,chunks=state$chunks,
    summary=state$summary,reasons=state$reasons,
    files=data.frame(path=relative,bytes=unname(file.info(files)$size),
      md5=unname(tools::md5sum(files)),stringsAsFactors=FALSE))
  pending <- file.path(work,'manifest.rds.pending')
  if (file.exists(pending)) unlink(pending)
  cn_stream_save(manifest,file.path(work,'manifest.rds'))
  if (!file.rename(work,target)) stop('Completed directory could not be published.',call.=FALSE)
  invisible(manifest)
}

cn_stream_verify <- function(directory,manifest) {
  if (!identical(manifest$schema,1L) || !identical(manifest$status,'completed') || !is.data.frame(manifest$files) ||
      any(grepl('(^[/\\\\]|[.][.]|:)',manifest$files$path)))
    stop('Invalid local run manifest.',call.=FALSE)
  hashes <- unname(tools::md5sum(file.path(directory,manifest$files$path)))
  if (anyNA(hashes) || !identical(hashes,manifest$files$md5))
    stop('Output checksum verification failed.',call.=FALSE)
  invisible(TRUE)
}

collect_cn_stream <- function(output_dir) {
  manifest <- readRDS(file.path(output_dir,'manifest.rds'))
  cn_stream_verify(output_dir,manifest)
  chunks <- lapply(seq_len(manifest$chunks),function(i)
    readRDS(file.path(output_dir,'chunks',sprintf('part-%08d.rds',i))))
  cleaned <- do.call(rbind,lapply(chunks,`[[`,'cleaned'))
  review <- do.call(rbind,lapply(chunks,`[[`,'review'))
  rownames(cleaned) <- rownames(review) <- NULL
  list(cleaned=cleaned,review=review,summary=manifest$summary,reasons=manifest$reasons,
       spec=manifest$signature$config$spec)
}
