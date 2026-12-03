## mxPathDiagram -- draw an OpenMx RAM model as a path diagram with nimaid.
##
##   source("r/mxPathDiagram.R")
##   mxPathDiagram(fit, "graphs/model.png")              # estimates on the paths
##   mxPathDiagram(fit, "graphs/model.svg", values = "label")
##   cat(mxPathDiagram(fit))                             # the pathDiagram text only
##
## Reads the model's RAM matrices: A (one-headed paths, A[to, from]), S
## (variances on the diagonal, covariances off it) and M (means, drawn from the
## triangle). A path is drawn when it is free, fixed at a non-zero value, or set
## by a definition variable (label "data.x": drawn as a diamond). Free paths
## carry their estimate; with a fitted model, those with Wald p > `alpha` are
## dotted. Colours follow Hermine Maes's palette by name (A red, C blue, E
## yellow); pass `classes` for your own. Needs the nimaid command with
## pathDiagram support (github.com/lf-araujo/nimaid, branch pathdiagram).

mxPathDiagram <- function(model, file = NULL, group = NULL, drop = NULL,
                          values = c("estimate", "label", "both", "none"),
                          digits = 2, alpha = 0.05, classes = maesClasses(),
                          rank = NULL, title = NULL, theme = NULL, scale = 2,
                          nimaid = NULL) {
  values <- match.arg(values)
  ram <- ramModel(model, group)
  vars <- colnames(ram$A$values)
  latent <- ram@latentVars
  manifest <- ram@manifestVars
  keep <- vars
  if (!is.null(drop)) keep <- vars[!grepl(drop, vars)]
  prefix <- if (identical(ram, model)) "" else paste0(ram$name, ".")
  pvals <- waldP(model)

  fmt <- function(v) {
    t <- sprintf("%.*f", digits, v)
    if (as.numeric(t) == 0) sprintf("%.*f", digits, 0) else t   # no "-0.00"
  }
  value <- function(mat, i, j) {
    ## The text on a path: its estimate, label or both (free); the definition
    ## variable (data.x); nothing for a fixed structural value.
    lab <- mat$labels[i, j]
    if (!is.na(lab) && startsWith(lab, "data.")) return(lab)
    if (!mat$free[i, j] || values == "none") return("")
    est <- fmt(mat$values[i, j])
    switch(values, estimate = est, label = ifelse(is.na(lab), est, lab),
           both = if (is.na(lab)) est else paste(lab, "=", est))
  }
  dotted <- function(mat, name, i, j) {
    ## Not significant: a free path whose Wald p exceeds alpha.
    if (!mat$free[i, j] || is.null(pvals)) return(FALSE)
    lab <- mat$labels[i, j]
    key <- if (!is.na(lab)) lab else sprintf("%s%s[%d,%d]", prefix, name, i, j)
    p <- pvals[key]
    !is.na(p) && p > alpha
  }
  present <- function(mat, i, j) {
    lab <- mat$labels[i, j]
    mat$free[i, j] || mat$values[i, j] != 0 || (!is.na(lab) && startsWith(lab, "data."))
  }
  edge <- function(from, arrow, to, mat, name, i, j) {
    arrow <- if (dotted(mat, name, i, j)) sub("--", "-.-", arrow, fixed = TRUE) else arrow
    v <- value(mat, i, j)
    paste0("  ", from, " ", arrow, " ", to, if (nzchar(v)) paste0(" : ", v) else "")
  }

  out <- c("pathDiagram")
  if (!is.null(title)) out <- c(out, paste("  title", title))
  lat <- intersect(latent, keep)
  man <- intersect(manifest, keep)
  if (length(lat)) out <- c(out, paste("  latent", paste(lat, collapse = ", ")))
  if (length(man)) out <- c(out, paste("  observed", paste(man, collapse = ", ")))

  A <- ram$A; S <- ram$S
  for (j in seq_along(vars)) for (i in seq_along(vars)) {
    if (!(vars[i] %in% keep && vars[j] %in% keep) || i == j) next
    if (present(A, i, j)) out <- c(out, edge(vars[j], "-->", vars[i], A, "A", i, j))
  }
  for (i in seq_along(vars)) for (j in i:length(vars)) {
    if (!(vars[i] %in% keep && vars[j] %in% keep)) next
    if (present(S, i, j)) out <- c(out, edge(vars[i], "<-->", vars[j], S, "S", i, j))
  }
  if (!is.null(ram$M)) {
    M <- ram$M
    for (j in seq_along(vars)) {
      if (!(vars[j] %in% keep)) next
      if (present(M, 1, j)) out <- c(out, edge("1", "-->", vars[j], M, "M", 1, j))
    }
  }

  for (cl in names(classes)) {
    k <- classes[[cl]]
    members <- keep[grepl(k$match, keep) & keep %in% latent]
    if (!length(members)) next
    style <- c(fill = k$fill, stroke = k$stroke, color = k$text, line = k$line)
    style <- style[!vapply(style, is.null, logical(1))]
    out <- c(out, paste0("  classDef ", cl, " ", paste(names(style), style, sep = ":", collapse = ",")),
             paste0("  class ", paste(members, collapse = ","), " ", cl))
  }
  for (r in names(rank)) out <- c(out, paste0("  rank ", r, ": ", paste(rank[[r]], collapse = ", ")))
  text <- paste(out, collapse = "\n")
  if (is.null(file)) return(structure(text, class = c("pathDiagram", "character")))
  drawPathDiagram(text, file, theme = theme, scale = scale, nimaid = nimaid)
}

print.pathDiagram <- function(x, ...) { cat(x, "\n"); invisible(x) }

maesClasses <- function() {
  ## Hermine Maes's palette: additive genetic red, shared environment blue,
  ## unique environment yellow (by the first letter of the latent's name).
  list(A = list(match = "^A", fill = "#c81900", stroke = "#000000", text = "#ffffff", line = "#c81900"),
       C = list(match = "^C", fill = "#0019c8", stroke = "#000000", text = "#ffffff", line = "#0019c8"),
       E = list(match = "^E", fill = "#ffc800", stroke = "#000000", text = "#ffffff", line = "#ffc800"))
}

ramModel <- function(model, group = NULL) {
  ## The RAM model to draw: `model` itself, the submodel named `group`, or the
  ## first RAM submodel (a multigroup twin model: one group is enough).
  isRam <- function(m) !is.null(m$A) && !is.null(m$S) && inherits(m$expectation, "MxExpectationRAM")
  if (!is.null(group)) {
    m <- model[[group]]
    if (is.null(m) || !isRam(m)) stop("mxPathDiagram: no RAM group '", group, "'")
    return(m)
  }
  if (isRam(model)) return(model)
  for (m in model@submodels) if (isRam(m)) return(m)
  stop("mxPathDiagram: not a RAM model (build it with type = \"RAM\" and mxPath)")
}

waldP <- function(model) {
  ## Two-sided Wald p per free parameter, named like summary()'s rows; NULL
  ## for a model that has not been run or has no standard errors.
  if (!model@.wasRun) return(NULL)
  sp <- tryCatch(summary(model)$parameters, error = function(e) NULL)
  if (is.null(sp) || is.null(sp$Std.Error) || all(is.na(sp$Std.Error))) return(NULL)
  p <- 2 * stats::pnorm(-abs(sp$Estimate / sp$Std.Error))
  keys <- ifelse(is.na(sp$name) | !nzchar(sp$name),
                 sprintf("%s[%s,%s]", sp$matrix, sp$row, sp$col), sp$name)
  stats::setNames(p, keys)
}

findNimaid <- function(nimaid = NULL) {
  cands <- c(nimaid, getOption("mxPathDiagram.nimaid"), Sys.which("nimaid"),
             file.path(Sys.getenv("NIMBLE_DIR", path.expand("~/.nimble")), "bin", "nimaid"))
  cands <- cands[nzchar(cands) & file.exists(cands)]
  if (!length(cands)) stop("mxPathDiagram: nimaid not found -- install github.com/lf-araujo/nimaid ",
                           "or set options(mxPathDiagram.nimaid = \"/path/to/nimaid\")")
  cands[[1]]
}

drawPathDiagram <- function(text, file, theme = NULL, scale = 2, nimaid = NULL) {
  ## Draw pathDiagram text into `file` (.png, .svg or .gif); returns `file`.
  exe <- findNimaid(nimaid)
  src <- tempfile(fileext = ".mmd")
  on.exit(unlink(src))
  writeLines(text, src)
  dir.create(dirname(file), recursive = TRUE, showWarnings = FALSE)
  args <- c(if (!is.null(theme)) paste0("--theme=", theme),
            if (scale != 2) paste0("--scale=", scale), shQuote(src), shQuote(file))
  msg <- suppressWarnings(system2(exe, args, stdout = TRUE, stderr = TRUE))
  if (!is.null(attr(msg, "status")) && attr(msg, "status") != 0)
    stop("nimaid: ", paste(msg, collapse = "\n"))
  invisible(file)
}
