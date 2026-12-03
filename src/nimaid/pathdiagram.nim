## Path diagrams for structural equation models (`pathDiagram`), in the RAM
## conventions: latent variables in circles, observed ones in boxes, the
## constant `1` as a triangle; one-headed arrows for regressions, loadings and
## means, two-headed curved arrows for covariances and, as loops, variances; a
## diamond on a path whose value is a definition variable (`data.age1`).
##
##   pathDiagram
##     title Latent growth
##     latent Int, Shape, A1["A"]
##     observed y1, y2
##     A1 --> Int : 0.89
##     A1 -.-> Shape : -0.03          (dotted: e.g. not significant)
##     Int --> y1
##     Shape --> y1 : data.age1       (a diamond: the loading is the variable age1)
##     y1 <--> y1 : 0.24              (variance: a loop)
##     Int <--> Shape : 0.1           (covariance)
##     1 --> Int : -0.88              (mean)
##     classDef A fill:#c81900,stroke:#000,color:#fff,line:#c81900
##     class A1 A
##     rank 0: A1                     (optional: the row, and order, of nodes)
##
## Rows come from the paths (a node sits below everything that points at it);
## the order within a row reduces crossings; the triangle sits at the left of
## the row below what it points at. Paths take their source's `line` colour.
import std/[strutils, math, options, tables, algorithm]
import gfx, theme, painter, chartkit, drawkit, styles

type
  PdKind = enum pkObserved, pkLatent, pkMean
  PdNode = ref object
    id, label, cls: string
    kind: PdKind
    rank, pinnedRank, pinnedOrder, order: int
    beside: PdNode                       ## a factor's single indicator sits by it
    x, y, w, h: float                    ## centre and size
  PdEdgeKind = enum ekPath, ekCov, ekVar
  PdEdge = object
    a, b: string
    kind: PdEdgeKind
    label: string
    dotted: bool
  PdClass = object
    fill, stroke, text, line: Option[Color]
  PdDoc = object
    title: string
    nodes: seq[PdNode]
    byId: Table[string, PdNode]
    edges: seq[PdEdge]
    classes: Table[string, PdClass]
  LabelBox = tuple[x0, y0, x1, y1: float]

const
  MeanId = "1"
  NodePx = 15.0         ## node captions
  LabelPx = 13.0        ## path values
  RowGap = 165.0        ## centre to centre, between rows
  NodeGap = 46.0        ## edge to edge, within a row
  StrokeW = 2.2
  HeadLen = 11.0
  HeadHalf = 5.0
  Dash = @[4.0, 5.0]

# -- parsing ---------------------------------------------------------------------

proc pdError(msg: string) {.noreturn.} =
  raise newException(ChartError, "Parse error: " & msg)

proc idLabel(s: string): (string, string) =
  ## `id` or `id["Label"]`
  let t = s.strip()
  let o = t.find('[')
  if o < 0: return (t, t)
  let c = t.rfind(']')
  (t[0 ..< o].strip(), unquote(t[o + 1 ..< (if c < o: t.len else: c)]))

proc node(doc: var PdDoc; id: string): PdNode =
  if id.len == 0 or ' ' in id: pdError("bad node name '" & id & "'")
  if id in doc.byId: return doc.byId[id]
  result = PdNode(id: id, label: id, kind: (if id == MeanId: pkMean else: pkObserved),
                  pinnedRank: -1, pinnedOrder: -1)
  doc.byId[id] = result
  doc.nodes.add result

proc parseClassDef(spec: string): PdClass =
  for part in spec.split(','):
    let kv = part.split(':', 1)
    if kv.len != 2: continue
    var c: Color
    if not tryParseColor(kv[1].strip(), c): pdError("bad colour '" & kv[1].strip() & "'")
    case kv[0].strip().toLowerAscii
    of "fill": result.fill = some(c)
    of "stroke": result.stroke = some(c)
    of "color", "text": result.text = some(c)
    of "line": result.line = some(c)
    else: discard

const Arrows = [("<-.->", ekCov, true), ("<-->", ekCov, false), ("-.->", ekPath, true), ("-->", ekPath, false)]

proc parsePathDiagram*(text: string): PdDoc =
  var started = false
  for raw in text.replace("\r\n", "\n").split('\n'):
    var line = raw
    let pc = line.find("%%")
    if pc >= 0: line = line[0 ..< pc]
    line = line.strip()
    if line.len == 0: continue
    if not started:
      if not line.startsWith("pathDiagram"): pdError("expected pathDiagram")
      started = true
      continue
    let word = line.split({' ', '\t'}, 1)[0]
    let rest = if line.len > word.len: line[word.len .. ^1].strip() else: ""
    case word
    of "title":
      result.title = unquote(rest)
    of "latent", "observed":
      for item in rest.split(','):
        if item.strip().len == 0: continue
        let (id, label) = idLabel(item)
        let n = result.node(id)
        n.label = label
        if id != MeanId: n.kind = (if word == "latent": pkLatent else: pkObserved)
    of "classDef":
      let sp = rest.split({' ', '\t'}, 1)
      if sp.len < 2: pdError("classDef needs a name and styles")
      result.classes[sp[0]] = parseClassDef(sp[1].strip())
    of "class":
      let sp = rest.rsplit({' ', '\t'}, 1)
      if sp.len < 2: pdError("class needs nodes and a class name")
      for id in sp[0].split(','):
        if id.strip().len > 0: result.node(id.strip()).cls = sp[1].strip()
    of "rank":
      let c = rest.find(':')
      if c < 0: pdError("rank needs 'rank N: a, b'")
      let r = try: parseInt(rest[0 ..< c].strip()) except ValueError: pdError("bad rank '" & rest[0 ..< c] & "'")
      var i = 0
      for id in rest[c + 1 .. ^1].split(','):
        if id.strip().len == 0: continue
        let n = result.node(id.strip())
        n.pinnedRank = r
        n.pinnedOrder = i
        inc i
    else:
      var found = false
      for (tok, kind, dotted) in Arrows:
        let p = line.find(tok)
        if p < 0: continue
        found = true
        let lhs = line[0 ..< p].strip()
        var rhs = line[p + tok.len .. ^1]
        var label = ""
        let c = rhs.find(':')
        if c >= 0:
          label = unquote(rhs[c + 1 .. ^1].strip())
          rhs = rhs[0 ..< c]
        let a = result.node(lhs)
        let b = result.node(rhs.strip())
        let k = if kind == ekCov and a == b: ekVar else: kind
        result.edges.add PdEdge(a: a.id, b: b.id, kind: k, label: label, dotted: dotted)
        break
      if not found: pdError("cannot read '" & line & "'")
  if not started: pdError("expected pathDiagram")
  if result.nodes.len == 0: pdError("a path diagram needs at least one variable")

# -- layout ------------------------------------------------------------------------

proc sizeNodes(doc: PdDoc) =
  for n in doc.nodes:
    let tw = textW(n.label, NodePx)
    case n.kind
    of pkLatent:
      let d = max(56.0, tw + 22)
      n.w = d; n.h = d
    of pkObserved:
      n.w = max(62.0, tw + 28); n.h = 50
    of pkMean:
      n.w = 54; n.h = 48

proc assignRanks(doc: PdDoc) =
  ## Longest path from the sources over the one-headed paths (the triangle's
  ## left out); pinned rows win. A cycle stops after one pass per node.
  for n in doc.nodes: n.rank = 0
  for _ in 0 .. doc.nodes.len:
    var changed = false
    for e in doc.edges:
      if e.kind != ekPath or e.a == MeanId: continue
      let a = doc.byId[e.a]
      let b = doc.byId[e.b]
      if a == b: continue
      let ra = if a.pinnedRank >= 0: a.pinnedRank else: a.rank
      if b.pinnedRank < 0 and b.rank < ra + 1:
        b.rank = ra + 1
        changed = true
    if not changed: break
  for n in doc.nodes:
    if n.pinnedRank >= 0: n.rank = n.pinnedRank
  # A latent measured by one observed variable alone (a polygenic score's
  # factor): the box sits beside it, in its row, not a row below.
  for v in doc.nodes:
    if v.kind != pkObserved or v.pinnedRank >= 0: continue
    var parents: seq[PdNode]
    var outgoing = false
    for e in doc.edges:
      if e.kind != ekPath: continue
      if e.b == v.id and e.a != MeanId: parents.add doc.byId[e.a]
      if e.a == v.id: outgoing = true
    if outgoing or parents.len != 1 or parents[0].kind != pkLatent: continue
    let u = parents[0]
    var observedKids = 0
    for e in doc.edges:
      if e.kind == ekPath and e.a == u.id and doc.byId[e.b].kind == pkObserved: inc observedKids
    if observedKids == 1:
      v.rank = u.rank
      v.beside = u
  if MeanId in doc.byId:
    let m = doc.byId[MeanId]
    if m.pinnedRank < 0:
      var r = -1
      for e in doc.edges:
        if e.a == MeanId and e.kind == ekPath: r = max(r, doc.byId[e.b].rank)
      m.rank = r + 1

proc rows(doc: PdDoc): seq[seq[PdNode]] =
  var top = 0
  for n in doc.nodes: top = max(top, n.rank)
  result = newSeq[seq[PdNode]](top + 1)
  for n in doc.nodes: result[n.rank].add n
  for r in 0 .. top:
    for i, n in result[r]: n.order = i

proc neighbours(doc: PdDoc; n: PdNode): seq[PdNode] =
  for e in doc.edges:
    if e.kind == ekVar: continue
    if e.a == n.id: result.add doc.byId[e.b]
    elif e.b == n.id: result.add doc.byId[e.a]

proc orderRows(doc: PdDoc; rs: var seq[seq[PdNode]]) =
  ## Barycentre sweeps: each node towards the mean position of its neighbours
  ## in the other rows. Pinned order wins; the triangle goes first; a factor's
  ## single indicator is put back beside it after each sort, on the outer side.
  proc key(n: PdNode; doc: PdDoc): float =
    if n.kind == pkMean: return -1e9
    if n.pinnedOrder >= 0: return float(n.pinnedOrder) - 1e6
    var s = 0.0
    var k = 0
    for m in doc.neighbours(n):
      if m.rank != n.rank:
        s += float(m.order); inc k
    if k == 0: float(n.order) else: s / float(k)
  for _ in 0 ..< 6:
    for r in 0 ..< rs.len:
      var keyed: seq[(float, int, PdNode)]
      var besides: seq[PdNode]
      for i, n in rs[r]:
        if n.beside != nil and n.beside.rank == r: besides.add n
        else: keyed.add (key(n, doc), i, n)
      keyed.sort(proc (x, y: (float, int, PdNode)): int = cmp((x[0], x[1]), (y[0], y[1])))
      var row: seq[PdNode]
      for t in keyed: row.add t[2]
      for b in besides:
        let at = row.find(b.beside)
        if float(at) < float(row.len - 1) / 2: row.insert(b, at)   # left half: to its left
        else: row.insert(b, at + 1)
      rs[r] = row
      for i, n in row: n.order = i

proc separate(row: seq[PdNode]; want: seq[float]): seq[float] =
  ## Positions as close to `want` as the order and gaps allow: pushed apart
  ## left to right and right to left, averaged, then made legal again.
  let n = row.len
  var l = want
  var r = want
  proc gap(i: int): float = row[i - 1].w / 2 + NodeGap + row[i].w / 2
  for i in 1 ..< n: l[i] = max(l[i], l[i - 1] + gap(i))
  for i in countdown(n - 2, 0): r[i] = min(r[i], r[i + 1] - gap(i + 1))
  result = newSeq[float](n)
  for i in 0 ..< n: result[i] = (l[i] + r[i]) / 2
  for i in 1 ..< n: result[i] = max(result[i], result[i - 1] + gap(i))

proc placeRows(doc: PdDoc; rs: seq[seq[PdNode]]) =
  ## Rows centred, then nodes pulled towards their neighbours in the other
  ## rows, keeping order and gaps; each row then slides as a whole under them.
  for r, row in rs:
    var width = 0.0
    for n in row: width += n.w
    width += NodeGap * float(max(0, row.len - 1))
    var x = -width / 2
    for n in row:
      n.x = x + n.w / 2
      n.y = float(r) * RowGap
      x += n.w + NodeGap
  proc pull(doc: PdDoc; n: PdNode): (float, int) =
    var s = 0.0
    var k = 0
    for m in doc.neighbours(n):
      if m.rank != n.rank: s += m.x; inc k
    (s, k)
  for _ in 0 ..< 12:
    for row in rs:
      if row.len == 0: continue
      var want = newSeq[float](row.len)
      for i, n in row:
        let (s, k) = pull(doc, n)
        want[i] = if n.kind == pkMean:          # just left of what it points at
                    block:
                      var lo = Inf
                      for e in doc.edges:
                        if e.a == n.id: lo = min(lo, doc.byId[e.b].x - doc.byId[e.b].w / 2)
                      if lo == Inf: n.x else: lo - 70
                  elif n.beside != nil: n.beside.x + (if n.order < n.beside.order: -1.0 else: 1.0) * 1e-3
                  elif k == 0: n.x
                  else: s / float(k)
      let xs = separate(row, want)
      for i, n in row: n.x = xs[i]
      # slide the whole row so that, on average, it sits under its neighbours
      var shift = 0.0
      var k = 0
      for n in row:
        if n.kind == pkMean or n.beside != nil: continue
        let (s, c) = pull(doc, n)
        if c > 0: shift += s / float(c) - n.x; inc k
      if k > 0:
        for n in row: n.x += shift / float(k)

# -- geometry ------------------------------------------------------------------------

proc unit(dx, dy: float): (float, float) =
  let l = sqrt(dx * dx + dy * dy)
  if l < 1e-9: (0.0, -1.0) else: (dx / l, dy / l)

proc border(n: PdNode; dx, dy: float): (float, float) =
  ## The point where a ray from the centre in direction (dx, dy) leaves the node.
  let (ux, uy) = unit(dx, dy)
  case n.kind
  of pkLatent:
    (n.x + ux * n.w / 2, n.y + uy * n.h / 2)
  of pkObserved:
    let sx = if abs(ux) < 1e-9: Inf else: (n.w / 2) / abs(ux)
    let sy = if abs(uy) < 1e-9: Inf else: (n.h / 2) / abs(uy)
    let s = min(sx, sy)
    (n.x + ux * s, n.y + uy * s)
  of pkMean:
    let r = n.h * 0.5
    (n.x + ux * r, n.y + uy * r)

# -- drawing ------------------------------------------------------------------------

type Painter = object
  sc: Pvg_Paint
  minX, minY, maxX, maxY: float
  labels: seq[LabelBox]

proc grow(p: var Painter; x, y: float) =
  p.minX = min(p.minX, x); p.maxX = max(p.maxX, x)
  p.minY = min(p.minY, y); p.maxY = max(p.maxY, y)

proc head(p: var Painter; x, y, dx, dy: float; c: Color) =
  ## A filled arrowhead with its tip at (x, y), pointing along (dx, dy).
  let (ux, uy) = unit(dx, dy)
  let bx = x - ux * HeadLen
  let by = y - uy * HeadLen
  kPoly(p.sc, [(x, y), (bx - uy * HeadHalf, by + ux * HeadHalf), (bx + uy * HeadHalf, by - ux * HeadHalf)],
        some(c), none(Color), 0)

proc stroke(p: var Painter; pts: openArray[(float, float)]; c: Color; dotted: bool) =
  kPath(p.sc, pts, false, none(Color), some(c), StrokeW, (if dotted: Dash else: @[]),
        PVG_STROKE_JOIN_ROUND, PVG_STROKE_CAP_ROUND)
  for (x, y) in pts: p.grow(x, y)

proc curve(p: var Painter; p0, c1, c2, p1: (float, float); c: Color; dotted: bool) =
  let sh = pvg_shape_new()
  discard pvg_shape_move_to(sh, cfloat(p0[0]), cfloat(p0[1]))
  discard pvg_shape_cubic_to(sh, cfloat(c1[0]), cfloat(c1[1]), cfloat(c2[0]), cfloat(c2[1]),
                             cfloat(p1[0]), cfloat(p1[1]))
  styleShape(sh, none(Color), some(c), StrokeW, (if dotted: Dash else: @[]),
             PVG_STROKE_JOIN_ROUND, PVG_STROKE_CAP_ROUND)
  discard pvg_scene_add(p.sc, sh)
  for t in [0.0, 0.25, 0.5, 0.75, 1.0]:
    let u = 1 - t
    p.grow(u*u*u*p0[0] + 3*u*u*t*c1[0] + 3*u*t*t*c2[0] + t*t*t*p1[0],
           u*u*u*p0[1] + 3*u*u*t*c1[1] + 3*u*t*t*c2[1] + t*t*t*p1[1])

proc bez(p0, c1, c2, p1: (float, float); t: float): (float, float) =
  let u = 1 - t
  (u*u*u*p0[0] + 3*u*u*t*c1[0] + 3*u*t*t*c2[0] + t*t*t*p1[0],
   u*u*u*p0[1] + 3*u*u*t*c1[1] + 3*u*t*t*c2[1] + t*t*t*p1[1])

proc overlaps(a, b: LabelBox): bool =
  a.x0 < b.x1 and b.x0 < a.x1 and a.y0 < b.y1 and b.y0 < a.y1

proc labelAt(p: var Painter; text: string; cands: openArray[(float, float)]; c: Color) =
  ## The value of a path at the first candidate point where it covers no other
  ## value (else the first), on a white backing so crossing lines stay apart.
  if text.len == 0 or cands.len == 0: return
  let w = textW(text, LabelPx) + 6
  let h = LabelPx * 1.25
  var pick = cands[0]
  for q in cands:
    let box: LabelBox = (q[0] - w / 2, q[1] - h / 2, q[0] + w / 2, q[1] + h / 2)
    var free = true
    for o in p.labels:
      if overlaps(box, o): free = false; break
    if free: pick = q; break
  let box: LabelBox = (pick[0] - w / 2, pick[1] - h / 2, pick[0] + w / 2, pick[1] + h / 2)
  p.labels.add box
  kRect(p.sc, box.x0, box.y0, w, h, some(rgba(255, 255, 255, 225)), none(Color), 0, 3)
  drawT(p.sc, text, pick[0], pick[1], LabelPx, c, vMiddle, aMiddle)
  p.grow(box.x0, box.y0); p.grow(box.x1, box.y1)

proc classOf(doc: PdDoc; n: PdNode): PdClass =
  ## The node's class, over the defaults: latent light, observed grey, the
  ## triangle and its paths orange.
  case n.kind
  of pkLatent: result = PdClass(fill: some(rgba(242, 242, 242)), stroke: some(rgba(0, 0, 0)),
                                text: some(rgba(0, 0, 0)), line: some(rgba(0, 0, 0)))
  of pkObserved: result = PdClass(fill: some(rgba(200, 200, 200)), stroke: some(rgba(0, 0, 0)),
                                  text: some(rgba(0, 0, 0)), line: some(rgba(0, 0, 0)))
  of pkMean: result = PdClass(fill: some(rgba(245, 245, 245)), stroke: some(rgba(255, 137, 21)),
                              text: some(rgba(255, 137, 21)), line: some(rgba(255, 137, 21)))
  let name = if n.cls.len > 0: n.cls elif n.kind == pkMean: "mean" else: ""
  if name in doc.classes:
    let c = doc.classes[name]
    if c.fill.isSome: result.fill = c.fill
    if c.stroke.isSome: result.stroke = c.stroke
    if c.text.isSome: result.text = c.text
    if c.line.isSome: result.line = c.line

proc loopSide(doc: PdDoc; n: PdNode): (float, float) =
  ## Where a variance loop goes: the side (up, down, left, right) that the
  ## node's other arrows leave most free.
  var dirs: seq[(float, float)]
  for e in doc.edges:
    if e.kind == ekVar: continue
    var m: PdNode = nil
    if e.a == n.id: m = doc.byId[e.b]
    elif e.b == n.id: m = doc.byId[e.a]
    if m != nil and m != n: dirs.add unit(m.x - n.x, m.y - n.y)
  var best = (0.0, -1.0)
  var bestScore = Inf
  for s in [(0.0, -1.0), (0.0, 1.0), (-1.0, 0.0), (1.0, 0.0)]:
    var score = if s[0] != 0: 0.4 else: -1.0   # above or below, unless crowded
    for d in dirs: score = max(score, d[0] * s[0] + d[1] * s[1] + (if s[0] != 0: 0.4 else: 0.0))
    if score < bestScore - 1e-6:
      bestScore = score; best = s
  best

proc drawNode(p: var Painter; doc: PdDoc; n: PdNode) =
  let c = doc.classOf(n)
  case n.kind
  of pkLatent:
    kCircle(p.sc, n.x, n.y, n.w / 2, c.fill, c.stroke, StrokeW)
  of pkObserved:
    kRect(p.sc, n.x - n.w / 2, n.y - n.h / 2, n.w, n.h, c.fill, c.stroke, StrokeW)
  of pkMean:
    kPoly(p.sc, [(n.x, n.y - n.h / 2), (n.x + n.w / 2, n.y + n.h / 2), (n.x - n.w / 2, n.y + n.h / 2)],
          c.fill, c.stroke, StrokeW)
  let ty = if n.kind == pkMean: n.y + n.h * 0.15 else: n.y
  drawT(p.sc, n.label, n.x, ty, NodePx, c.text.get(rgba(0, 0, 0)), vMiddle, aMiddle)
  p.grow(n.x - n.w / 2, n.y - n.h / 2); p.grow(n.x + n.w / 2, n.y + n.h / 2)

proc drawPath(p: var Painter; doc: PdDoc; e: PdEdge; col: Color) =
  let a = doc.byId[e.a]
  let b = doc.byId[e.b]
  let (s0, s1) = border(a, b.x - a.x, b.y - a.y)
  let (t0, t1) = border(b, a.x - b.x, a.y - b.y)
  let (ux, uy) = unit(t0 - s0, t1 - s1)
  p.stroke([(s0, s1), (t0 - ux * HeadLen * 0.8, t1 - uy * HeadLen * 0.8)], col, e.dotted)
  p.head(t0, t1, ux, uy, col)
  let at = proc (t: float): (float, float) = (s0 + (t0 - s0) * t, s1 + (t1 - s1) * t)
  if e.label.startsWith("data."):
    # a definition variable: a diamond on the path, its name beside it
    let (dx, dy) = at(0.62)
    let r = 8.0
    kPoly(p.sc, [(dx, dy - r), (dx + r, dy), (dx, dy + r), (dx - r, dy)],
          some(rgba(255, 255, 255)), some(rgba(0, 0, 0)), StrokeW)
    p.labelAt(e.label[5 .. ^1], [(dx, dy + r + 11), (dx + r + 20, dy), (dx - r - 20, dy)], rgba(0, 0, 0))
  else:
    var cands: seq[(float, float)]
    for t in [0.5, 0.4, 0.6, 0.3, 0.7, 0.25, 0.75]: cands.add at(t)
    p.labelAt(e.label, cands, col)

proc drawCov(p: var Painter; doc: PdDoc; e: PdEdge; col: Color; lastRank: int) =
  let a = doc.byId[e.a]
  let b = doc.byId[e.b]
  let mx = (a.x + b.x) / 2
  let my = (a.y + b.y) / 2
  var (nx, ny) = unit(-(b.y - a.y), b.x - a.x)       # a normal to a -> b
  if a.rank == b.rank:
    let up = a.rank < lastRank or lastRank == 0       # bulge out of the diagram
    if (ny > 0) == up: (nx, ny) = (-nx, -ny)
  let d = sqrt((b.x - a.x)^2 + (b.y - a.y)^2)
  let bulge = max(40.0, 0.28 * d)
  let cx = mx + nx * bulge
  let cy = my + ny * bulge
  let p0 = border(a, cx - a.x, cy - a.y)
  let p1 = border(b, cx - b.x, cy - b.y)
  let c1 = (p0[0] + (cx - p0[0]) * 0.66, p0[1] + (cy - p0[1]) * 0.66)
  let c2 = (p1[0] + (cx - p1[0]) * 0.66, p1[1] + (cy - p1[1]) * 0.66)
  p.curve(p0, c1, c2, p1, col, e.dotted)
  p.head(p0[0], p0[1], p0[0] - c1[0], p0[1] - c1[1], col)
  p.head(p1[0], p1[1], p1[0] - c2[0], p1[1] - c2[1], col)
  p.labelAt(e.label, [bez(p0, c1, c2, p1, 0.5), bez(p0, c1, c2, p1, 0.35), bez(p0, c1, c2, p1, 0.65)], col)

proc drawVar(p: var Painter; doc: PdDoc; e: PdEdge; col: Color) =
  ## A two-headed loop on the node's free side, its ends about 40 degrees
  ## either side of that direction (on a box's long side: two points on it).
  let n = doc.byId[e.a]
  let (sx, sy) = doc.loopSide(n)
  let ang = arctan2(sy, sx)
  let spread = 0.62
  var p0 = border(n, cos(ang - spread), sin(ang - spread))
  var p1 = border(n, cos(ang + spread), sin(ang + spread))
  if n.kind == pkObserved and abs(sx) < 0.5:
    let half = min(n.w * 0.3, 20.0)
    p0 = (n.x + sy * half, n.y + sy * n.h / 2)
    p1 = (n.x - sy * half, n.y + sy * n.h / 2)
  elif n.kind == pkObserved:
    let half = min(n.h * 0.3, 14.0)
    p0 = (n.x + sx * n.w / 2, n.y - sx * half)
    p1 = (n.x + sx * n.w / 2, n.y + sx * half)
  let reach = 30.0
  let flare = 0.55                     # the loop opens outwards: a rounder arc
  let o0 = (cos(ang - spread - flare), sin(ang - spread - flare))
  let o1 = (cos(ang + spread + flare), sin(ang + spread + flare))
  let c1 = (p0[0] + (o0[0] + sx) * reach * 0.75, p0[1] + (o0[1] + sy) * reach * 0.75)
  let c2 = (p1[0] + (o1[0] + sx) * reach * 0.75, p1[1] + (o1[1] + sy) * reach * 0.75)
  p.curve(p0, c1, c2, p1, col, e.dotted)
  p.head(p0[0], p0[1], p0[0] - c1[0], p0[1] - c1[1], col)
  p.head(p1[0], p1[1], p1[0] - c2[0], p1[1] - c2[1], col)
  let top = bez(p0, c1, c2, p1, 0.5)
  let off = if abs(sx) > 0.5: textW(e.label, LabelPx) / 2 + 6 else: 13.0
  p.labelAt(e.label, [(top[0] + sx * off, top[1] + sy * off)], col)

proc pathDiagramScene*(text: string; th: FlowTheme; fmTitle = ""): (Pvg_Paint, DiagramBounds) =
  var doc = parsePathDiagram(text)
  if fmTitle.len > 0 and doc.title.len == 0: doc.title = fmTitle
  sizeNodes(doc)
  assignRanks(doc)
  var rs = rows(doc)
  orderRows(doc, rs)
  placeRows(doc, rs)
  var p = Painter(sc: pvg_scene_new(), minX: Inf, minY: Inf, maxX: -Inf, maxY: -Inf)
  let lastRank = rs.len - 1
  # nodes' extents first, so labels avoid them
  for n in doc.nodes:
    p.labels.add (n.x - n.w / 2, n.y - n.h / 2, n.x + n.w / 2, n.y + n.h / 2)
  for e in doc.edges:
    let col = doc.classOf(doc.byId[e.a]).line.get(rgba(0, 0, 0))
    case e.kind
    of ekPath: p.drawPath(doc, e, col)
    of ekCov: p.drawCov(doc, e, col, lastRank)
    of ekVar: p.drawVar(doc, e, col)
  for n in doc.nodes: p.drawNode(doc, n)
  if doc.title.len > 0:
    let y = p.minY - 22
    drawT(p.sc, doc.title, (p.minX + p.maxX) / 2, y, 18, th.textColor, vMiddle, aMiddle)
    p.grow(p.minX, y - 14)
  (p.sc, (p.minX, p.minY, p.maxX, p.maxY))
