## TrueType font registration and outlines shared by SVG and raster output.
import std/[os, tables, unicode, math]

import ./[core, painttypes, ttf]

const TextDpi* = 96.0 / 72.0
var fonts: Table[string, Font]
var defaultFont: Font

proc readWhole(path: string): string =
  ## readFile without first zeroing the buffer it is about to fill.
  when declared(newStringUninit):
    var file: File
    if not open(file, path): raise newException(IOError, "cannot open " & path)
    defer: file.close()
    let n = int(file.getFileSize())
    result = newStringUninit(n)
    if n > 0 and file.readBuffer(addr result[0], n) != n:
      raise newException(IOError, "short read in " & path)
  else:
    result = readFile(path)

proc register(name: string, data: sink string): Pvg_Result =
  let f = parseFont(data)
  if f == nil: return PVG_RESULT_NOT_SUPPORTED
  fonts[name] = f
  if defaultFont == nil: defaultFont = f
  PVG_RESULT_SUCCESS

proc pvg_font_load_data*(name: cstring, data: cstring, size: uint32, mimetype: cstring, copy: bool): Pvg_Result =
  var s = newString(size.int)
  if size > 0: copyMem(addr s[0], data, size.int)
  register($name, s)
proc pvg_font_load*(path: cstring): Pvg_Result =
  if not fileExists($path): return PVG_RESULT_INVALID_ARGUMENT
  register(splitFile($path).name, readWhole($path))
proc pvg_font_unload*(path: cstring): Pvg_Result =
  fonts.del(splitFile($path).name); PVG_RESULT_SUCCESS

proc registeredFont*(name: string): Font =
  fonts.getOrDefault(name, defaultFont)

type
  GlyphPlace* = object
    code*: int
    x*, y*: float            ## baseline origin in font units (y-down), alignment applied
    line*: int
  LinePlace* = object
    text*: string
    x*, y*, width*: float    ## font units; (x, y) = line start on the baseline-relative grid
    unmapped*: bool          ## line has characters the font lacks
  TextPlace* = object
    scale*: float            ## px per font unit
    ascentPx*: float
    lineAdvance*: float      ## font units
    lineCount*: int
    glyphs*: seq[GlyphPlace]
    lines*: seq[LinePlace]

proc placeGlyphs*(fontName, text: string, size, alignX, alignY: float): TextPlace =
  ## Text layout: kerning, line advance (ascent - descent + lineGap), per-line alignment.
  let f = registeredFont(fontName)
  result.lineCount = 1
  if f == nil or size <= 0: return
  let s = size * TextDpi / f.unitsPerEm.float
  result.scale = s; result.ascentPx = f.ascent.float * s; result.lineAdvance = f.lineAdvance
  var cursor, y = 0.0
  var lastGid = -1
  var cur = LinePlace()
  template endLine() =
    cur.width = cursor; cur.y = y; result.lines.add cur
  for rune in text.runes:
    let code = int(rune)
    if code == 10:
      endLine(); cursor = 0; y += f.lineAdvance; cur = LinePlace(); inc result.lineCount
      continue
    if code == 13: continue
    cur.text.add rune
    let g = f.glyph(code)
    if g.gid == 0: cur.unmapped = true; continue     # unmapped: skipped, no advance
    let kx = if lastGid >= 0: f.kernPair(lastGid, g.gid) else: 0.0
    result.glyphs.add GlyphPlace(code: code, x: cursor + kx, y: y, line: result.lines.len)
    cursor += g.advance + kx
    lastGid = g.gid
  endLine()
  let h = result.lineCount.float * f.lineAdvance
  for ln in result.lines.mitems:
    ln.x = -ln.width * alignX; ln.y -= h * alignY
  for g in result.glyphs.mitems:
    g.x += result.lines[g.line].x; g.y -= h * alignY

proc glyphSegs*(fontName: string, code: int): seq[Seg] =
  ## One glyph outline in font units (y-down); moveTo/lineTo/quadTo(Q)/close.
  let f = registeredFont(fontName)
  if f != nil: result = f.glyph(code).segs

type TextLayout* = object
  segs*: seq[Seg]          ## font units, y-down, align applied
  lines*: int
  mat*: Mat                ## font units -> paint-local px

proc layoutText*(fontName, text: string, size, alignX, alignY: float): TextLayout =
  let pl = placeGlyphs(fontName, text, size, alignX, alignY)
  result.lines = pl.lineCount
  let f = registeredFont(fontName)
  if f == nil or size <= 0: return
  result.mat = Mat(a: pl.scale, d: pl.scale, f: pl.ascentPx)
  for g in pl.glyphs:
    for sg in f.glyph(g.code).segs:
      var t = sg
      for k in 0..<npts(sg.op):
        t.v[2*k] += g.x; t.v[2*k + 1] += g.y
      result.segs.add t

proc measureGlyph(f: Font, code: int, sc, gx, asc: float): GlyphExtent =
  ## Left and right edge of one flattened glyph with its pen at `gx` font units.
  var cmin = 1e30
  var cmax = -1e30
  var count = 0
  var first, last: Pt
  result = GlyphExtent(x0: 1e30, x1: -1e30)
  template add(px: float) =
    cmin = min(cmin, px); cmax = max(cmax, px); inc count
  template push() =
    if count >= 2:
      result.x0 = min(result.x0, cmin); result.x1 = max(result.x1, cmax); result.ok = true
  template restart(p: Pt) =
    cmin = 1e30; cmax = -1e30; count = 0
    add(p.x)
  for sg in f.glyph(code).segs:
    case sg.op
    of 'M':
      push()
      first = pt(sc * (sg.v[0] + gx), sc * sg.v[1] + asc); last = first
      restart(first)
    of 'L':
      last = pt(sc * (sg.v[0] + gx), sc * sg.v[1] + asc)
      add(last.x)
    of 'Q':
      let p0 = last
      let q = pt(sc * (sg.v[0] + gx), sc * sg.v[1] + asc)
      let p3 = pt(sc * (sg.v[2] + gx), sc * sg.v[3] + asc)
      let p1 = p0 + (q - p0) * (2.0 / 3.0); let p2 = p3 + (q - p3) * (2.0 / 3.0)
      let dd = max((p0 - p1*2.0 + p2).len, (p1 - p2*2.0 + p3).len)
      let n = clamp(int(ceil(sqrt(0.75 * dd / 0.05))), 1, 200)
      for i in 1..n:
        let t = i / n; let u = 1 - t
        add(u*u*u*p0.x + 3*u*u*t*p1.x + 3*u*t*t*p2.x + t*t*t*p3.x)
      last = p3
    else:
      push()
      restart(first); last = first
  push()

proc glyphExtent(f: Font, code: int, sc: float): GlyphExtent =
  ## The extent at pen position 0, computed once per size.
  let key = (code, sc)
  f.extents.withValue(key, hit):
    return hit[]
  result = measureGlyph(f, code, sc, 0.0, 0.0)
  f.extents[key] = result

proc textExtentX*(fontName, text: string, size: float): tuple[x0, x1: float, ok: bool] =
  ## Left and right edge of the laid-out outlines (left/top alignment), exactly as flattening
  ## the whole string would give. Cached glyph extents find the outermost glyphs; only those
  ## are then measured at their real positions, which avoids any difference in rounding.
  let f = registeredFont(fontName)
  if f == nil or size <= 0: return
  let sc = size * TextDpi / f.unitsPerEm.float
  let asc = f.ascent.float * sc
  const slack = 1e-6                    # far above the rounding error, far below a pixel
  var spans: seq[tuple[code: int, pen, lo, hi: float]]
  var lo = 1e30
  var hi = -1e30
  var cursor = 0.0
  var lastGid = -1
  for rune in text.runes:
    let code = int(rune)
    if code == 10: cursor = 0; continue
    if code == 13: continue
    let gid = f.glyph(code).gid
    if gid == 0: continue
    let kx = if lastGid >= 0: f.kernPair(lastGid, gid) else: 0.0
    let e = f.glyphExtent(code, sc)
    if e.ok:
      let pen = cursor + kx
      let span = (code: code, pen: pen, lo: sc * pen + e.x0, hi: sc * pen + e.x1)
      spans.add span
      lo = min(lo, span.lo); hi = max(hi, span.hi)
    cursor += f.glyph(code).advance + kx
    lastGid = gid
  result = (1e30, -1e30, false)
  for sp in spans:
    if sp.lo <= lo + slack or sp.hi >= hi - slack:
      let e = f.measureGlyph(sp.code, sc, sp.pen, asc)
      if e.ok:
        result.x0 = min(result.x0, e.x0); result.x1 = max(result.x1, e.x1); result.ok = true

proc cachedWidth*(fontName, text: string, size: float,
                  measure: proc(fontName, text: string, size: float): float {.nimcall.}): float =
  ## Layout asks for the same labels repeatedly; widths are remembered per loaded font.
  let f = registeredFont(fontName)
  if f == nil: return measure(fontName, text, size)
  let key = (size, text)
  f.widths.withValue(key, hit):
    return hit[]
  result = measure(fontName, text, size)
  if f.widths.len >= 4096: f.widths.clear()
  f.widths[key] = result
