## Scanline coverage rasteriser.
## 16 sub-scanlines, exact horizontal coverage, true nonzero / even-odd winding.
import std/[math, algorithm]
import core
from ./painttypes import Ramp

export painttypes.Ramp

const SS = 16
type
  Mask* = object
    x0*, y0*, w*, h*: int
    cov*: seq[float32]           ## w*h, 0..1
  Layer* = object
    w*, h*: int
    px*: seq[float32]            ## premultiplied RGBA, w*h*4

proc newLayer*(w, h: int): Layer = Layer(w: w, h: h, px: newSeq[float32](w * h * 4))

type Cross = tuple[x: float32, dir: int8]

type Edge = object
  ax, ay, dxdy: float
  k0, k1: int
  dir: int8

proc rasterize*(polys: seq[Poly], evenOdd: bool, cw, ch: int): Mask =
  let b = bounds(polys)
  if not b.ok: return
  let x0 = max(0, int(floor(b.x0))); let x1 = min(cw, int(ceil(b.x1)))
  let y0 = max(0, int(floor(b.y0))); let y1 = min(ch, int(ceil(b.y1)))
  if x1 <= x0 or y1 <= y0: return
  let w = x1 - x0; let h = y1 - y0
  result = Mask(x0: x0, y0: y0, w: w, h: h, cov: newSeq[float32](w * h))
  let nsub = h * SS
  var edges: seq[Edge]
  for p in polys:
    let n = p.pts.len
    if n < 2: continue
    for i in 0..<n:
      let a = p.pts[i]; let c = p.pts[if i + 1 == n: 0 else: i + 1]
      if a.y == c.y: continue
      let (ax, ay, bx, by, dir) = if a.y < c.y: (a.x, a.y, c.x, c.y, 1'i8) else: (c.x, c.y, a.x, a.y, -1'i8)
      let k0 = max(0, int(ceil((ay - y0.float) * SS - 0.5)))
      let k1 = min(nsub - 1, int(ceil((by - y0.float) * SS - 0.5)) - 1)
      if k1 < k0: continue
      edges.add Edge(ax: ax, ay: ay, dxdy: (bx - ax) / (by - ay), k0: k0, k1: k1, dir: dir)
  # edges listed by the sub-scanline they start on
  var head = newSeq[int32](nsub)
  var next = newSeq[int32](edges.len)
  for i in 0 ..< nsub: head[i] = -1
  for i in countdown(edges.high, 0):
    next[i] = head[edges[i].k0]
    head[edges[i].k0] = int32(i)
  var active: seq[int32]    # edge of each entry in xs, kept in left-to-right order
  var xs: seq[Cross]
  var ids: seq[tuple[x: float32, id: int32]]
  var acc = newSeq[float32](w + 2)
  var dif = newSeq[float32](w + 2)
  let wt = 1'f32 / SS
  for row in 0..<h:
    var lo = w + 1
    var hi = -1
    for s in 0..<SS:
      let k = row * SS + s
      let ys = y0.float + (k.float + 0.5) / SS
      # drop finished edges, then add the ones starting here
      var m = 0
      for i in 0 ..< active.len:
        if edges[active[i]].k1 >= k:
          active[m] = active[i]; inc m
      active.setLen(m)
      var e = head[k]
      var added = 0
      while e >= 0:
        active.add e; inc added
        e = next[e]
      if active.len < 2: continue
      xs.setLen(active.len)
      for i in 0 ..< active.len:
        let ed = addr edges[active[i]]
        xs[i] = (float32(ed.ax + (ys - ed.ay) * ed.dxdy - x0.float), ed.dir)
      # restore left-to-right order, moving the edge ids along with their crossings
      var sorted = true
      for i in 1 ..< xs.len:
        if xs[i].x < xs[i - 1].x: sorted = false; break
      if not sorted:
        if added > 16:
          ids.setLen(active.len)
          for i in 0 ..< active.len: ids[i] = (xs[i].x, active[i])
          ids.sort(proc(a, b: tuple[x: float32, id: int32]): int = cmp(a.x, b.x))
          for i in 0 ..< active.len:
            active[i] = ids[i].id
            xs[i] = (ids[i].x, edges[ids[i].id].dir)
        else:
          for i in 1 ..< xs.len:
            let v = xs[i]
            let id = active[i]
            var j = i - 1
            while j >= 0 and xs[j].x > v.x:
              xs[j + 1] = xs[j]; active[j + 1] = active[j]
              dec j
            xs[j + 1] = v; active[j + 1] = id
      var wind = 0
      for i in 0 ..< xs.len - 1:
        wind += xs[i].dir.int
        if (if evenOdd: (wind and 1) != 0 else: wind != 0):
          let a = max(0'f32, xs[i].x); let c = min(w.float32, xs[i + 1].x)
          if c <= a: continue
          let ia = int(a); let ib = int(c)
          lo = min(lo, ia); hi = max(hi, ib)
          if ia == ib: acc[ia] += (c - a) * wt
          else:
            acc[ia] += (ia.float32 + 1 - a) * wt
            acc[ib] += (c - ib.float32) * wt
            dif[ia + 1] += wt; dif[ib] -= wt
    if hi < 0: continue
    {.push checks: off.}    # lo..hi were already bounds-checked by the writes to acc above
    var run = 0'f32     # all weights are multiples of 1/16, so this returns to 0 exactly past `hi`
    for x in lo .. min(hi, w - 1):
      run += dif[x]
      result.cov[row * w + x] = clamp(acc[x] + run, 0'f32, 1'f32)
    for x in lo .. min(hi + 1, w + 1): acc[x] = 0; dif[x] = 0
    {.pop.}

{.push checks: off.}   # indices come from the integer mask rectangle, clipped to the layer
proc blend*(L: var Layer, m: Mask, r, g, b, a: float) =
  ## Source-over of a straight colour through a coverage mask.
  if m.w == 0: return
  let opaque = a == 1.0
  let (sr, sg, sb) = (float32(r), float32(g), float32(b))
  for y in 0..<m.h:
    var i = ((y + m.y0) * L.w + m.x0) * 4
    let row = y * m.w
    for x in 0..<m.w:
      let c = m.cov[row + x]
      if c > 0:
        if opaque and c >= 1:
          L.px[i] = sr; L.px[i + 1] = sg; L.px[i + 2] = sb; L.px[i + 3] = 1
        else:
          let ca = c.float * a
          let inv = float32(1 - ca)
          L.px[i]     = L.px[i] * inv + float32(r * ca)
          L.px[i + 1] = L.px[i + 1] * inv + float32(g * ca)
          L.px[i + 2] = L.px[i + 2] * inv + float32(b * ca)
          L.px[i + 3] = L.px[i + 3] * inv + float32(ca)
      i += 4

{.pop.}

proc compositeGroup*(dst: var Layer, src: Layer, opacity: float) =
  for i in 0..<dst.w * dst.h:
    let sa = src.px[i * 4 + 3] * opacity.float32
    if src.px[i * 4 + 3] <= 0: continue
    let inv = 1 - sa
    for c in 0..2: dst.px[i * 4 + c] = dst.px[i * 4 + c] * inv + src.px[i * 4 + c] * opacity.float32
    dst.px[i * 4 + 3] = dst.px[i * 4 + 3] * inv + sa

proc blendGradient*(L: var Layer, m: Mask, ramp: ref Ramp, radial: bool, t: array[6, float],
                    devToImg: Mat, alpha: float) =
  ## Gradient fill (nanosvg model: t maps image space to unit gradient space, 256-entry ramp, pad spread).
  if m.w == 0: return
  for y in 0..<m.h:
    for x in 0..<m.w:
      let c = m.cov[y * m.w + x]
      if c <= 0: continue
      let p = devToImg.apply(float(x + m.x0) + 0.5, float(y + m.y0) + 0.5)
      let g = if radial:
          let gx = p.x * t[0] + p.y * t[2] + t[4]
          let gy = p.x * t[1] + p.y * t[3] + t[5]
          sqrt(gx * gx + gy * gy)
        else: p.x * t[1] + p.y * t[3] + t[5]
      let col = ramp[][clamp(int(g * 255), 0, 255)]
      let ca = c * col[3] * alpha.float32
      let i = ((y + m.y0) * L.w + x + m.x0) * 4
      let inv = 1 - ca
      L.px[i] = L.px[i] * inv + col[0] * ca
      L.px[i + 1] = L.px[i + 1] * inv + col[1] * ca
      L.px[i + 2] = L.px[i + 2] * inv + col[2] * ca
      L.px[i + 3] = L.px[i + 3] * inv + ca
