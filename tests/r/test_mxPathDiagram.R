## Draws a fitted RAM LGCM (single-indicator score factor Ap -> PGS, A/E-style
## components on intercept and slope, age as definition variable on the slope
## loadings), simulated with mxGenerateData, and checks the pathDiagram text.
##   Rscript tests/r/test_mxPathDiagram.R [out-dir]     (nimaid on PATH, or
##   options(mxPathDiagram.nimaid = ...); without it only the text is checked)
suppressMessages(library(OpenMx))
here <- dirname(normalizePath(sub("--file=", "", grep("--file=", commandArgs(FALSE), value = TRUE))))
source(file.path(here, "..", "..", "r", "mxPathDiagram.R"))
out <- commandArgs(TRUE)[1]
if (is.na(out)) out <- tempdir()

set.seed(1)
n <- 800
ages <- data.frame(age1 = rnorm(n, -0.5, 0.1), age2 = rnorm(n, 0, 0.1),
                   age3 = rnorm(n, 0.5, 0.1), age4 = rnorm(n, 1, 0.1))
ys <- paste0("y", 1:4)
build <- function(data) mxModel("LGCM", type = "RAM",
  manifestVars = c("PGS", ys), latentVars = c("Ap", "E1", "E2", "Int", "Shape"),
  mxPath("Ap", "PGS", values = 1, free = FALSE),
  mxPath("Ap", c("Int", "Shape"), values = c(0.3, 0), labels = c("p_I", "p_S")),
  mxPath("E1", c("Int", "Shape"), values = c(0.8, 0.1), labels = c("e11", "e21")),
  mxPath("E2", "Shape", values = 0.2, labels = "e22"),
  mxPath(c("Ap", "E1", "E2"), arrows = 2, values = 1, free = FALSE),
  mxPath("Int", ys, values = 1, free = FALSE),
  mxPath("Shape", ys, labels = paste0("data.age", 1:4), free = FALSE),
  mxPath(ys, arrows = 2, values = 0.25, labels = "res"),
  mxPath("PGS", arrows = 2, values = 0.05, free = FALSE),
  mxPath("one", c("Int", "Shape"), values = c(0, -0.5), labels = c("mI", "mS")),
  mxData(data, type = "raw"))
truth <- build(cbind(ages, PGS = 0, y1 = 0, y2 = 0, y3 = 0, y4 = 0))
invisible(capture.output(sim <- mxGenerateData(truth, nrows = n)))
sim[, names(ages)] <- ages
fit <- mxRun(build(sim), silent = TRUE)

txt <- unclass(mxPathDiagram(fit))
lines <- strsplit(txt, "\n")[[1]]
stopifnot(lines[1] == "pathDiagram",
          "  latent Ap, E1, E2, Int, Shape" %in% lines,
          "  Ap --> PGS" %in% lines,                          # fixed loading: no value
          "  Shape --> y3 : data.age3" %in% lines,            # definition variable
          any(grepl("^  Ap -\\.-> Shape : ", lines)),         # true value 0: not significant
          any(grepl("^  E1 --> Int : 0\\.8", lines)),
          any(grepl("^  y1 <--> y1 : 0\\.2", lines)),
          any(grepl("^  1 --> Shape : -0\\.5", lines)),       # mean
          "  class Ap A" %in% lines, "  class E1,E2 E" %in% lines,
          !any(grepl("-0\\.00|\\.\\d{3}", lines)))            # two decimals, no -0.00
both <- unclass(mxPathDiagram(fit, values = "both"))
stopifnot(grepl("e11 = 0\\.8", both))
stopifnot(!grepl("Ap", unclass(mxPathDiagram(fit, drop = "^Ap$|^PGS$"))))

exe <- tryCatch(findNimaid(), error = function(e) "")
if (nzchar(exe)) {
  png <- mxPathDiagram(fit, file.path(out, "lgcm-fit.png"))
  svg <- mxPathDiagram(fit, file.path(out, "lgcm-fit.svg"), values = "label")
  stopifnot(file.size(png) > 1000, any(grepl("<svg", readLines(svg, warn = FALSE))))
  cat("drawn:", png, svg, "\n")
} else cat("nimaid not found: drawing skipped\n")
cat("mxPathDiagram ok\n")
