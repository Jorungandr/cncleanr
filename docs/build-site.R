stopifnot(as.character(packageVersion("cncleanr")) == read.dcf("DESCRIPTION")[1, "Version"])
pkgdown::build_site(install = FALSE, new_process = FALSE, preview = FALSE, quiet = FALSE)
root <- "outputs/site31/public"
pages <- c("index.html", "articles/index.html", "reference/index.html", "news/index.html",
           paste0("articles/", c("finance", "recruitment", "statistics", "streaming"), ".html"),
           paste0("reference/", getNamespaceExports("cncleanr"), ".html"))
stopifnot(all(file.exists(file.path(root, pages))))
cat("Verified", length(pages), "documentation entry points.\n")
