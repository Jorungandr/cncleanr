# Rscript docs/stream-cleaning-audit.R <installed-library> [retained-business-cases.csv]
source('docs/audit-setup.R')
for (helper in c("cn_stream_save", "cn_stream_read", "cn_stream_batch", "cn_stream_config"))
  assign(helper, getFromNamespace(helper, "cncleanr"))
(function() {
  root <- tempfile('cncleanr-stream-audit-')
  dir.create(root)
  on.exit(unlink(root,recursive=TRUE))
  input <- file.path(root,'input.csv')
  raw <- data.frame(id=c('0001','0001','0003','0004','0005'),
    amount=c('3','bad,"\nline','暂无','4百元','1e-999'),
    estimate=c('约3万','5万+','暂无','wrong','3'),
    interval=c('大于3','3-5','暂无','bad','小于-3'),stringsAsFactors=FALSE)
  spec <- data.frame(column=c('amount','estimate','interval'),
    parser=c('number','quantity','range'),unit=c('百元','','千元'),stringsAsFactors=FALSE)
  write.csv(raw,input,row.names=FALSE,fileEncoding='UTF-8')
  invalid_config <- spec
  invalid_config$unit[2L] <- 'unknown'
  error <- tryCatch(clean_cn_csv_stream(input,invalid_config,file.path(root,'bad-unit')),error=identity)
  stopifnot(inherits(error,'error'),grepl('estimate',conditionMessage(error),fixed=TRUE))
  invalid_config <- spec
  invalid_config$format <- c('native','percent_points','native')
  invalid_config$unit[2L] <- '万元'
  error <- tryCatch(clean_cn_csv_stream(input,invalid_config,file.path(root,'bad-format')),error=identity)
  stopifnot(inherits(error,'error'),grepl('estimate',conditionMessage(error),fixed=TRUE))
  run <- function(name,chunk=2L,...) clean_cn_csv_stream(input,spec,file.path(root,name),
    id_column='id',chunk_size=chunk,...)
  expected <- clean_cn_table(raw,spec,'id')
  expected$review <- expected$review[order(expected$review$source_row,expected$review$field),]
  rownames(expected$review) <- NULL
  for (chunk in c(1L,2L,3L,100L)) {
    name <- paste0('chunk-',chunk)
    manifest <- run(name,chunk)
    actual <- collect_cn_stream(file.path(root,name))
    stopifnot(identical(actual,expected),manifest$rows==5,manifest$status=='completed')
  }
  pause <- run('resume',2L,max_chunks=1L)
  stopifnot(pause$status=='paused',pause$rows==2,!file.exists(file.path(root,'resume')))
  manifest <- run('resume',2L,resume=TRUE)
  stopifnot(identical(collect_cn_stream(file.path(root,'resume')),expected),
    identical(run('resume',2L,resume=TRUE),manifest))
  bad <- function(code) inherits(tryCatch(force(code),error=identity),'error')
  fault <- new.env(parent=environment(clean_cn_csv_stream))
  original_save <- cn_stream_save
  fault$cn_stream_save <- function(value,path) {
    original_save(value,path)
    if (grepl('part-00000002.rds$',path)) stop('Injected interruption after writing a chunk.')
  }
  interrupted <- clean_cn_csv_stream
  environment(interrupted) <- fault
  stopifnot(bad(interrupted(input,spec,file.path(root,'interrupted'),id_column='id',chunk_size=2L)),
            !dir.exists(file.path(root,'interrupted.lock')))
  run('interrupted',2L,resume=TRUE)
  stopifnot(identical(collect_cn_stream(file.path(root,'interrupted')),expected))
  fault <- new.env(parent=environment(clean_cn_csv_stream))
  fault$write.table <- function(...) stop('Injected CSV write failure.')
  interrupted <- clean_cn_csv_stream
  environment(interrupted) <- fault
  stopifnot(bad(interrupted(input,spec,file.path(root,'export-failure'),id_column='id',chunk_size=2L)))
  run('export-failure',2L,resume=TRUE)
  stopifnot(identical(collect_cn_stream(file.path(root,'export-failure')),expected))
  fault <- new.env(parent=environment(clean_cn_csv_stream))
  fault$file <- function(description,open='',...) {
    if (basename(description)=='review.csv' && open=='wt') stop('Injected output-open failure.')
    base::file(description,open=open,...)
  }
  interrupted <- clean_cn_csv_stream
  environment(interrupted) <- fault
  stopifnot(bad(interrupted(input,spec,file.path(root,'open-failure'),id_column='id',chunk_size=2L)))
  run('open-failure',2L,resume=TRUE)
  stopifnot(identical(collect_cn_stream(file.path(root,'open-failure')),expected))
  fault <- new.env(parent=environment(clean_cn_csv_stream))
  fault$file.rename <- function(from,to) FALSE
  interrupted <- clean_cn_csv_stream
  environment(interrupted) <- fault
  stopifnot(bad(interrupted(input,spec,file.path(root,'publish-failure'),id_column='id',chunk_size=2L)))
  run('publish-failure',2L,resume=TRUE)
  stopifnot(identical(collect_cn_stream(file.path(root,'publish-failure')),expected))
  run('checkpoint-corruption',2L,max_chunks=1L)
  checkpoint <- file.path(root,'checkpoint-corruption.work','checkpoint-00000001.rds')
  state <- readRDS(checkpoint)
  state$rows <- 4
  saveRDS(state,checkpoint)
  stopifnot(bad(run('checkpoint-corruption',2L,resume=TRUE)))
  run('changed',2L,max_chunks=1L)
  changed <- raw
  changed$amount[1] <- '4'
  write.csv(changed,input,row.names=FALSE,fileEncoding='UTF-8')
  stopifnot(bad(run('changed',2L,resume=TRUE)))
  write.csv(raw,input,row.names=FALSE,fileEncoding='UTF-8')
  stopifnot(bad(run('changed',3L,resume=TRUE)))
  fault <- new.env(parent=environment(clean_cn_csv_stream))
  original_read <- cn_stream_read
  modified <- FALSE
  fault$cn_stream_read <- function(connection,chunk_size,header=NULL) {
    value <- original_read(connection,chunk_size,header)
    if (!modified) {
      modified <<- TRUE
      write.csv(changed,input,row.names=FALSE,fileEncoding='UTF-8')
    }
    value
  }
  interrupted <- clean_cn_csv_stream
  environment(interrupted) <- fault
  stopifnot(bad(interrupted(input,spec,file.path(root,'changed-during-read'),id_column='id',chunk_size=2L)),
            !dir.exists(file.path(root,'changed-during-read')))
  write.csv(raw,input,row.names=FALSE,fileEncoding='UTF-8')
  corrupt <- file.path(root,'resume','chunks','part-00000001.rds')
  writeBin(as.raw(0:10),corrupt)
  stopifnot(bad(collect_cn_stream(file.path(root,'resume'))))
  for (name in c('empty','parsed','missing','failed')) {
    values <- switch(name,empty=character(),parsed=c('3','4'),missing=c('暂无','-'),failed=c('bad','wrong'))
    data <- data.frame(id=rep('0001',length(values)),amount=values,stringsAsFactors=FALSE)
    write.csv(data,input,row.names=FALSE,fileEncoding='UTF-8')
    config <- spec[1,,drop=FALSE]
    clean_cn_csv_stream(input,config,file.path(root,name),id_column='id',chunk_size=1L)
    result <- collect_cn_stream(file.path(root,name))
    stopifnot(nrow(result$cleaned)==length(values),
      nrow(result$review)==if(name=='failed') 2L else 0L)
  }
  data <- data.frame(id=as.character(1:8),share=c('15','15%','约15','1 234','暂无','1e-323','R M B15','保密'))
  write.csv(data,input,row.names=FALSE,fileEncoding='UTF-8')
  config <- data.frame(column='share',parser='quantity',unit='',format='percent_points')
  config$missing <- list(c('暂无','保密'))
  clean_cn_csv_stream(input,config,file.path(root,'percent'),id_column='id',chunk_size=3L)
  result <- collect_cn_stream(file.path(root,'percent'))
  stopifnot(identical(result$cleaned$share__value,c(.15,.15,.15,12.34,NA,NA,NA,NA)),
    identical(result$cleaned$share__qualifier,c('exact','exact','approx','exact',NA,NA,NA,NA)),
    identical(result$review$source_row,c(6L,7L)))
  clean_cn_csv_stream(input,config,file.path(root,'percent-single'),id_column='id',chunk_size=1L)
  stopifnot(identical(collect_cn_stream(file.path(root,'percent-single')),result))
  prefix <- data.frame(a=c('RMB15','bad'),a__source=c('keep','keep too'))
  prefix_config <- data.frame(column=c('a','a__source'),parser=c('number','number'),
    unit='',format=c('percent_points','native'))
  transformed <- cn_stream_batch(prefix,cn_stream_config(prefix_config))
  stopifnot(identical(transformed$cleaned$a__source,prefix$a__source),
            identical(transformed$cleaned$a__source__status,c('needs_review','needs_review')))
  for (encoding in c('UTF-8','GB18030','latin1')) {
    data <- data.frame(id=c('café','café'),amount=c('3','4'),stringsAsFactors=FALSE)
    write.csv(data,input,row.names=FALSE,fileEncoding=encoding)
    clean_cn_csv_stream(input,spec[1,,drop=FALSE],file.path(root,paste0('encoding-',encoding)),
      id_column='id',chunk_size=1L,encoding=encoding)
    stopifnot(identical(collect_cn_stream(file.path(root,paste0('encoding-',encoding)))$cleaned$id,data$id))
  }
  for (i in 1:3) {
    text <- c('id,amount\n0001,"unterminated',
              'id,amount\n0001,3,4','id,amount,extra\n0001,3')[i]
    writeLines(text,input,useBytes=TRUE)
    stopifnot(bad(clean_cn_csv_stream(input,spec[1,,drop=FALSE],file.path(root,paste0('malformed-',i)),
      id_column='id',chunk_size=1L)),!dir.exists(file.path(root,paste0('malformed-',i))))
  }
  writeBin(c(as.raw(c(0xef,0xbb,0xbf)),charToRaw('id,amount\n0001,3')),input)
  clean_cn_csv_stream(input,spec[1,,drop=FALSE],file.path(root,'bom-final-line'),id_column='id',chunk_size=1L)
  stopifnot(identical(collect_cn_stream(file.path(root,'bom-final-line'))$cleaned$amount__value,300))
  writeBin(c(charToRaw('id,amount\n0001,'),as.raw(c(0xc3,0x28))),input)
  stopifnot(bad(clean_cn_csv_stream(input,spec[1,,drop=FALSE],file.path(root,'invalid-encoding'),
    id_column='id',chunk_size=1L)),!dir.exists(file.path(root,'invalid-encoding')))
  csv_cases <- c(
    'id,amount\n0001,3\n\n',
    '\n\nid,amount\n0001,3\n\n0002,4\n',
    '"id","am\nount"\n"0001","3"\n"0002","4"\n',
    'id,amount\r\n"line\r\n""quoted""",3\r\n0002,4',
    'amount\n""\n3\n')
  for (i in seq_along(csv_cases)) {
    writeBin(charToRaw(csv_cases[i]),input)
    reference <- suppressWarnings(read.csv(input,colClasses='character',na.strings=character(),
      check.names=FALSE,fileEncoding='UTF-8'))
    # Base read.csv skips a quoted empty record in a one-column CSV.
    if (i == 5L) reference <- data.frame(amount = c("", "3"), stringsAsFactors = FALSE)
    configuration <- data.frame(column=tail(names(reference),1),parser='number',unit='百元')
    id <- if('id' %in% names(reference)) 'id' else NULL
    target <- file.path(root,paste0('csv-boundary-',i))
    clean_cn_csv_stream(input,configuration,target,id_column=id,chunk_size=1L)
    stopifnot(identical(collect_cn_stream(target),clean_cn_table(reference,configuration,id)))
  }
  same_numbers <- function(actual,expected) {
    gold <- suppressWarnings(as.double(expected))
    stopifnot(identical(is.na(actual),is.na(gold)))
    keep <- which(!is.na(gold))
    equal <- actual[keep]==gold[keep]
    finite <- is.finite(actual[keep]) & is.finite(gold[keep])
    equal[finite] <- abs(actual[keep][finite]-gold[keep][finite]) <=
      1e-12*pmax(1,abs(gold[keep][finite]))
    all(equal)
  }
  verify_sources <- function(file,label) {
    cases <- read.csv(file,colClasses='character',na.strings=character(),fileEncoding='UTF-8')
    groups <- split(seq_len(nrow(cases)),interaction(cases$source,cases$field,cases$unit,drop=TRUE))
    for (i in seq_along(groups)) {
      data <- cases[groups[[i]],,drop=FALSE]
      data$text <- data$raw
      write.csv(data,input,row.names=FALSE,fileEncoding='UTF-8')
      configuration <- data.frame(column='text',parser='number',unit=data$unit[1])
      target <- file.path(root,paste0(label,'-',i))
      clean_cn_csv_stream(input,configuration,target,id_column='case_id',chunk_size=137L)
      result <- collect_cn_stream(target)
      stopifnot(same_numbers(result$cleaned$text__value,data$expected_value),
        nrow(result$review)==0L,identical(result$cleaned$case_id,data$case_id))
      for (column in names(data))
        stopifnot(identical(result$cleaned[[column]],data[[column]]))
    }
    cat('PASS:',nrow(cases),label,'new-source numeric fields\n')
  }
  verify_sources('docs/fixtures/stream-source-cases.csv','offline')
  verify_sources('docs/fixtures/stream-price-cases.csv','prices')
  verify_sources('docs/fixtures/stream-counter-cases.csv','platform-counters')
  if (length(args)>2L) verify_sources(args[3L],'downloaded')
  verify_business <- function(file) {
    cases <- read.csv(file,colClasses='character',na.strings=character(),check.names=FALSE,fileEncoding='UTF-8')
    cases <- cases[cases$expected_status!='business_review',,drop=FALSE]
    groups <- split(seq_len(nrow(cases)),interaction(cases$parser,cases$parser_unit,drop=TRUE))
    for (i in seq_along(groups)) {
      data <- cases[groups[[i]],,drop=FALSE]
      write.csv(data,input,row.names=FALSE,fileEncoding='UTF-8')
      configuration <- data.frame(column='parse_input',parser=data$parser[1],unit=data$parser_unit[1])
      target <- file.path(root,paste0('business-',i))
      clean_cn_csv_stream(input,configuration,target,id_column='case_id',chunk_size=137L)
      result <- collect_cn_stream(target)
      range <- data$parser[1]=='range'
      values <- result$cleaned[[if(range) 'parse_input__lower' else 'parse_input__value']]
      stopifnot(same_numbers(values,data$expected_value),
        identical(result$cleaned$case_id,data$case_id),
        identical(result$review$source_row,which(data$expected_status=='reject')))
      if(range) stopifnot(same_numbers(result$cleaned$parse_input__upper,data$expected_upper))
      if(data$parser[1]=='quantity') {
        expected <- data$expected_qualifier
        expected[expected==''] <- NA_character_
        stopifnot(identical(result$cleaned$parse_input__qualifier,expected))
      }
    }
    cat('PASS:',nrow(cases),'retained business parser fields through streaming input/output\n')
  }
  verify_business(if(length(args)>1L) args[2L] else 'docs/fixtures/business-cases.csv')
  installed <- find.package('cncleanr')
  if (file.exists(file.path(installed,'Meta','package.rds'))) {
    previous <- Sys.getenv('R_LIBS',unset=NA_character_)
    on.exit(if(is.na(previous)) Sys.unsetenv('R_LIBS') else Sys.setenv(R_LIBS=previous),add=TRUE)
    Sys.setenv(R_LIBS=paste(unique(c(dirname(installed),.libPaths())),collapse=.Platform$path.sep))
    write.csv(raw,input,row.names=FALSE,fileEncoding='UTF-8')
    configuration <- file.path(root,'job.rds')
    saveRDS(list(spec=spec,id_column='id',chunk_size=2L),configuration)
    target <- file.path(root,'cli')
    log <- file.path(root,'cli.log')
    arguments <- c(shQuote('docs/stream-cleaning-cli.R'),shQuote(input),shQuote(configuration),shQuote(target))
    status <- system2(file.path(R.home('bin'),'Rscript'),arguments,stdout=log,stderr=log)
    if(status!=0L) stop(paste(readLines(log,warn=FALSE),collapse='\n'))
    stopifnot(identical(collect_cn_stream(target),expected))
    status <- system2(file.path(R.home('bin'),'Rscript'),c(arguments,'--resume'),stdout=log,stderr=log)
    stopifnot(status==0L)
    cat('PASS: installed-package CLI configuration and completed-run replay\n')
  } else cat('CLI subprocess deferred to the independent installed-package audit\n')
  cat('PASS: streaming CSV, all batch sizes, resume, checksums, edge inputs and field rules\n')
})()
