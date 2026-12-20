# Repository example. Source explicitly from the checkout root.
clean_cn_csv <- function(input, spec, output_dir, id_column = NULL, chunk_size = 10000L) {
  scalar_text <- function(x) is.character(x) && length(x)==1L &&
    is.null(dim(x)) && !is.na(x) && nzchar(x)
  if (!scalar_text(input) || !file.exists(input) || dir.exists(input))
    stop('`input` must name an existing CSV file.',call.=FALSE)
  if (!scalar_text(output_dir) || file.exists(output_dir))
    stop('`output_dir` must name a new directory.',call.=FALSE)
  raw <- withCallingHandlers(
    read.csv(input,colClasses='character',na.strings=character(),fill=FALSE,
             check.names=FALSE,fileEncoding='UTF-8'),
    warning=function(w) stop(conditionMessage(w),call.=FALSE))
  if (.row_names_info(raw,1L)>0L)
    stop("CSV records have more fields than the header.",call.=FALSE)
  result <- cncleanr::clean_cn_table(raw,spec,id_column,chunk_size)
  parent <- dirname(output_dir)
  dir.create(parent,recursive=TRUE,showWarnings=FALSE)
  if (!dir.exists(parent)) stop('Output parent could not be created.',call.=FALSE)
  parent <- normalizePath(parent,mustWork=TRUE)
  target <- file.path(parent,basename(output_dir))
  staging <- tempfile('.cncleanr-staging-',tmpdir=parent)
  dir.create(staging)
  on.exit(if(dir.exists(staging)) unlink(staging,recursive=TRUE),add=TRUE)
  for (name in c('cleaned','review','summary','reasons'))
    write.csv(result[[name]],file.path(staging,paste0(name,'.csv')),
      row.names=FALSE,na='',fileEncoding='UTF-8')
  saveRDS(result,file.path(staging,'result.rds'))
  if (file.exists(target) || !file.rename(staging,target))
    stop('Results could not be published to the new output directory.',call.=FALSE)
  invisible(result)
}
