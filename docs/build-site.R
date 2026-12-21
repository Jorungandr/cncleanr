stopifnot(as.character(packageVersion("cncleanr")) == read.dcf("DESCRIPTION")[1, "Version"])
pkgdown::build_site(install = FALSE, new_process = FALSE, preview = FALSE, quiet = FALSE)
root <- "outputs/site31/public"
pages <- c("index.html", "articles/index.html", "reference/index.html", "news/index.html",
           paste0("articles/", c("finance", "recruitment", "statistics", "streaming"), ".html"),
           paste0("reference/", getNamespaceExports("cncleanr"), ".html"))
stopifnot(all(file.exists(file.path(root, pages))))
cat("Verified", length(pages), "documentation entry points.\n")

# pkgdown also renders repository markdown at the root. Keep its supporting
# files on GitHub and point the generated pages to their original paths.
for (page in c("CONTRIBUTING.html", "README_EN.html")) {
  path <- file.path(root, page)
  if (!file.exists(path)) next
  html <- readLines(path, encoding = "UTF-8", warn = FALSE)
  html <- gsub('href="README.html"', 'href="index.html"', html, fixed = TRUE)
  html <- gsub('href="docs/([^"#]+)[.]html', 'href="docs/\\1.md', html)
  html <- gsub('href="docs/', 'href="https://github.com/Jorungandr/cncleanr/blob/main/docs/',
               html, fixed = TRUE)
  writeLines(enc2utf8(html), path, useBytes = TRUE)
}

for (path in list.files(root, pattern = "[.]html$", recursive = TRUE, full.names = TRUE)) {
  page <- xml2::read_html(path)
  links <- xml2::xml_attr(xml2::xml_find_all(page, "//a[@href]"), "href")
  links <- sub("[?#].*$", "", links)
  local <- unique(links[nzchar(links) & !grepl("^([a-zA-Z]+:|//)", links)])
  missing <- local[!file.exists(file.path(dirname(path), utils::URLdecode(local)))]
  if (length(missing)) stop("Broken links in ", path, ": ", paste(missing, collapse = ", "))
}
cat("All local page links resolve.\n")
