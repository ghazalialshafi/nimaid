# 10. Path diagrams for structural equation models

`pathDiagram` draws a structural equation model in the RAM conventions used by
OpenMx, lavaan and Onyx: latent variables in circles, observed variables in
boxes, the constant `1` as a triangle, one-headed arrows for regressions,
loadings and means, two-headed arrows for covariances and, as loops, variances.

<img src="../images/26-pathdiagram.png" width="720">

```
pathDiagram
  latent Ap1, Aq1, E1, Int, Shape
  observed PGS, y1, y2
  Ap1 --> PGS : 0.99
  Ap1 --> Int : -0.11
  Ap1 -.-> Shape : -0.03
  Int --> y1
  Shape --> y1 : data.age1
  y1 <--> y1 : 0.24
  Int <--> Shape : 0.10
  1 --> Int : -0.88
  classDef A fill:#c81900,stroke:#000,color:#fff,line:#c81900
  class Ap1,Aq1 A
```

| Line | Draws |
|---|---|
| `latent a, b["Label"]` / `observed c, d` | circles / boxes (an undeclared variable is observed) |
| `a --> b : value` | a one-headed path, its value on it |
| `a -.-> b` | the same, dotted (e.g. not significant) |
| `a <--> b` / `a <-.-> b` | a two-headed curved covariance |
| `a <--> a` | a variance: a loop on the node's free side |
| `1 --> a` | a mean: a path from the triangle |
| `... : data.x` | a path set by the definition variable `x`: a diamond on it |
| `classDef name fill:..,stroke:..,color:..,line:..` | a style; `line` colours the paths leaving the node |
| `class a,b name` | apply it (`mean` styles the triangle) |
| `rank N: a, b` | pin nodes to row N, in this order (rows count from 0, top) |
| `title text` | a title |

Layout: a node sits one row below the lowest variable pointing at it; within a
row, nodes are ordered and placed near their neighbours to reduce crossings. A
latent variable measured by a single observed variable (a polygenic score's
factor) keeps the box beside it, and the triangle sits next to what it points
at. Use `rank` when the automatic choice is not the one you want.

## From an OpenMx model

`r/mxPathDiagram.R` writes this text from a RAM model (`type = "RAM"`, built
with `mxPath`) and draws it:

```r
source("r/mxPathDiagram.R")
fit <- mxRun(model)
mxPathDiagram(fit, "model.png")                    # estimates; Wald p > .05 dotted
mxPathDiagram(fit, "model.svg", values = "both")   # "label = estimate"
mxPathDiagram(fit, group = "MZ", drop = "_T2$")    # one group, twin 1 only: the text
```

Colours follow Hermine Maes's palette by the latent's first letter (A red, C
blue, E yellow); pass `classes = list(name = list(match = "regex", fill = ...,
line = ...))` for others. `tests/r/test_mxPathDiagram.R` fits a simulated
latent growth model and checks the result.
