# Run only in a fresh Rscript process against an installed package.
# Rscript docs/native-stress.R [iterations]
library(cncleanr)
invisible(compiler::enableJIT(0))
args <- commandArgs(TRUE)
n <- if (length(args)) as.integer(args[1]) else 100L
stopifnot(length(n) == 1L, is.finite(n), n >= 1L)
ns <- asNamespace("cncleanr")
normalize <- ns$C_normalize_characters
simple <- ns$C_simple_numbers
boundary <- ns$C_decimal_boundary
scanner <- ns$C_csv_block
raw_text <- charToRaw(enc2utf8('id,x\n1,"\u4e07"\n'))
initial <- c(0,1,1,0,0,1,0)
sep <- charToRaw(",")
x <- c(NA_character_, "  \uff11 ", strrep("\uff12", 500), "a", "\U00020000")
ref <- c(NA_character_, "1", strrep("2", 500), "a", "\U00020000")
probe <- function() {
  stopifnot(identical(.Call(normalize,x,TRUE),ref),
            identical(.Call(simple,c("1","-2","3%"), NA_real_),c(1,-2,.03)),
            .Call(boundary,"1.7976931348623158e308") == .Machine$double.xmax,
            .Call(scanner,raw_text,sep,initial)[2] == 3)
}
probe()
local({
  gctorture(TRUE)
  tryCatch({probe();probe()}, finally = gctorture(FALSE))
})
cat("PASS: forced GC across all registered routines\n")
set.seed(3617)
large <- rep(x, 4000)
expected <- rep(ref,4000)
before <- sum(gc()[,2])
for (i in seq_len(n)) {
  stopifnot(identical(.Call(normalize,large,TRUE),expected))
  values <- sample.int(1e7,20000,replace=TRUE)
  stopifnot(identical(.Call(simple,as.character(values),NA_real_),as.double(values)))
  for (j in 1:50) {
    block <- as.raw(sample.int(256,sample.int(64,1),replace=TRUE)-1L)
    tryCatch(.Call(scanner,block,sep,initial),error=function(e) NULL)
  }
  probe()
  if (i %% 25L == 0) cat(i, "live heap MiB", sum(gc()[,2]), "\n")
}
cat("PASS:", n, "batches; starting live heap MiB",before,"\n")
