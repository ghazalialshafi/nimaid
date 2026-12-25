## PureVG-backed text measurement and label drawing, with colour-emoji runs.
## Fonts are registered by file name (without extension).
import std/[os, strutils]
import gfx, label, theme
import private/labelpictures
import purevg/[core, fonts, painttypes]

var loadedFontName* = ""

type Run = object
  text: string
  isEmoji: bool

proc splitRuns(line: string): seq[Run] =
  var i = 0
  var start = 0          # plain text waiting to be emitted starts here
  while i < line.len:
    let n =
      if labelPictureProvider.clusterLength.isNil: 0
      else: labelPictureProvider.clusterLength(line, i)
    if n > 0:
      if i > start: result.add Run(text: line.substr(start, i - 1))
      result.add Run(text: line.substr(i, i + n - 1), isEmoji: true)
      i += n
      start = i
    else:
      inc i
  if line.len > start: result.add Run(text: line.substr(start))

proc measureText(font, txt: string, size: float): float =
  let box = textExtentX(font, txt, cfloat(size).float)
  let width = cfloat(box.x1 - box.x0)
  if box.ok and width > 0: float(width + 2 * cfloat(box.x0))
  else: float(txt.len) * size * 0.6

proc textWidth(txt: string, size: float): float =
  if txt.len == 0: return 0
  cachedWidth(loadedFontName, txt, size, measureText)

proc lineWidth(line: string, size: float): float =
  for r in splitRuns(line):
    result += (if r.isEmoji: size * labelPictureProvider.advanceEm else: textWidth(r.text, size))

proc measureLine*(text: string, size: float): float = lineWidth(text, size)
  ## Width in px of one line of text at `size` (points, like every pvg_* text size); emoji advance included.

proc installMeasurer() =
  setTextMeasurer(proc(text: string, fontSize: float32, isTitle: bool): tuple[w, h: float32] =
    let lines = text.splitLines()
    var w = 0.0
    for l in lines: w = max(w, lineWidth(l, float(fontSize)))
    (float32(w), float32(float(fontSize) * 1.5 * float(max(1, lines.len)))))

proc initTextMetrics*(fontPath: string): bool =
  ## Loads a TTF through PureVG and routes label measurement through it.
  if not fileExists(fontPath): return false
  if pvg_font_load(fontPath.cstring) != PVG_RESULT_SUCCESS: return false
  loadedFontName = splitFile(fontPath).name
  installMeasurer()
  true

proc initTextMetricsData*(name, data: string): bool =
  ## Like initTextMetrics, but the TrueType font is already in memory; it is registered as `name`.
  if pvg_font_load_data(name.cstring, data.cstring, uint32(data.len), "ttf", true) != PVG_RESULT_SUCCESS: return false
  loadedFontName = name
  installMeasurer()
  true

proc drawLabel*(scene: Pvg_Paint, text: string, cx, cy, size: float, color: Color, alignTop = false, alignLeft = false) =
  ## Multi-line label centred on cx (and on cy, or hanging from cy when alignTop). Emoji drawn as SVG pictures.
  let lines = labelText(text).splitLines()
  let lineH = size * 1.5
  let top = if alignTop: cy else: cy - lineH * float(lines.len) / 2
  for i, line in lines:
    let y = top + (float(i) + 0.5) * lineH
    let runs = splitRuns(line)
    if runs.len == 1 and not runs[0].isEmoji:
      # text-only line: centre-anchored (robust in SVG viewers with different glyph widths)
      let t = pvg_text_new()
      discard pvg_text_set_font(t, loadedFontName.cstring)
      discard pvg_text_set_size(t, cfloat(size))
      discard pvg_text_set_text(t, runs[0].text.cstring)
      discard pvg_text_set_color(t, color.r, color.g, color.b)
      discard pvg_text_align(t, (if alignLeft: 0.0 else: 0.5), 0.5)
      discard pvg_paint_translate(t, cfloat(cx), cfloat(y))
      discard pvg_scene_add(scene, t)
      continue
    var x = if alignLeft: cx else: cx - lineWidth(line, size) / 2
    for r in runs:
      if r.isEmoji:
        let svg = labelPictureProvider.svgForCluster(r.text)
        let ew = size * labelPictureProvider.advanceEm
        if svg.len > 0:
          let pic = pvg_picture_new()
          if pvg_picture_load_data(pic, svg.cstring, uint32(svg.len), "svg", nil, true) == PVG_RESULT_SUCCESS:
            discard pvg_picture_set_size(pic, cfloat(ew), cfloat(ew))
            discard pvg_paint_translate(pic, cfloat(x), cfloat(y - ew / 2))
            discard pvg_scene_add(scene, pic)
          else: discard pvg_paint_rel(pic)
        x += ew
      else:
        let t = pvg_text_new()
        discard pvg_text_set_font(t, loadedFontName.cstring)
        discard pvg_text_set_size(t, cfloat(size))
        discard pvg_text_set_text(t, r.text.cstring)
        discard pvg_text_set_color(t, color.r, color.g, color.b)
        discard pvg_text_align(t, 0.0, 0.5)
        discard pvg_paint_translate(t, cfloat(x), cfloat(y))
        discard pvg_scene_add(scene, t)
        x += textWidth(r.text, size)
