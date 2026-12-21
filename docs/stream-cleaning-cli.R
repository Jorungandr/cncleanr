# Rscript docs/stream-cleaning-cli.R input.csv config.rds output-directory [--resume]
args <- commandArgs(trailingOnly=TRUE)
if (!length(args) %in% 3:4 || (length(args)==4L && args[4L]!='--resume'))
  stop('Usage: Rscript docs/stream-cleaning-cli.R input.csv config.rds output-directory [--resume]',call.=FALSE)
source('docs/stream-cleaning.R',encoding='UTF-8')
job <- readRDS(args[2L])
if (is.data.frame(job)) job <- list(spec=job)
if (!is.list(job) || is.null(names(job)) || anyDuplicated(names(job)) ||
    !'spec' %in% names(job) ||
    any(!names(job) %in% c('spec','id_column','chunk_size','encoding','max_chunks','missing','compress')))
  stop('The local configuration must contain spec and supported stream options.',call.=FALSE)
result <- do.call(clean_cn_csv_stream,c(list(input=args[1L],output_dir=args[3L],
  resume=length(args)==4L),job))
cat('status',result$status,'; records',result$rows,'\n')
print(result$summary)
