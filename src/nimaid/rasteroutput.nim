## Raster output for recorded diagrams.
import ./[gfx, painter, theme, dagre_adapter, png]
import ./purevg as real

proc toReal(n: Node): real.Pvg_Paint =
  var p: real.Pvg_Paint
  case n.kind
  of nkScene:
    p = real.pvg_scene_new()
    for k in n.kids: discard real.pvg_scene_add(p, toReal(k))
  of nkShape:
    p = real.pvg_shape_new()
    for c in n.cmds:
      case c.op
      of 'M': discard real.pvg_shape_move_to(p, cfloat(c.v[0]), cfloat(c.v[1]))
      of 'L': discard real.pvg_shape_line_to(p, cfloat(c.v[0]), cfloat(c.v[1]))
      of 'C': discard real.pvg_shape_cubic_to(p, cfloat(c.v[0]), cfloat(c.v[1]), cfloat(c.v[2]), cfloat(c.v[3]), cfloat(c.v[4]), cfloat(c.v[5]))
      else: discard real.pvg_shape_close(p)
    if n.hasFill: discard real.pvg_shape_set_fill_color(p, n.fill[0], n.fill[1], n.fill[2], n.fill[3])
    if n.fillGrad != nil: discard real.pvg_shape_set_fill_gradient(p, n.fillGrad)
    if n.hasStroke and n.sw > 0:
      discard real.pvg_shape_set_stroke_width(p, cfloat(n.sw))
      discard real.pvg_shape_set_stroke_color(p, n.stroke[0], n.stroke[1], n.stroke[2], n.stroke[3])
      if n.strokeGrad != nil: discard real.pvg_shape_set_stroke_gradient(p, n.strokeGrad)
      discard real.pvg_shape_set_stroke_join(p, n.join)
      discard real.pvg_shape_set_stroke_cap(p, n.cap)
      if n.dash.len > 0:
        var d = newSeq[cfloat](n.dash.len)
        for i, v in n.dash: d[i] = cfloat(v)
        discard real.pvg_shape_set_stroke_dash(p, addr d[0], uint32(d.len), 0.0)
  of nkText:
    p = real.pvg_text_new()
    discard real.pvg_text_set_font(p, n.font.cstring)
    discard real.pvg_text_set_size(p, cfloat(n.size))
    discard real.pvg_text_set_text(p, n.text.cstring)
    discard real.pvg_text_set_color(p, n.color[0], n.color[1], n.color[2])
    discard real.pvg_text_align(p, cfloat(n.ax), cfloat(n.ay))
  of nkPicture:
    p = real.pvg_picture_new()
    if real.pvg_picture_load_data(p, n.svg.cstring, uint32(n.svg.len), "svg", nil, true) == real.PVG_RESULT_SUCCESS:
      discard real.pvg_picture_set_size(p, cfloat(n.pw), cfloat(n.ph))
  if n.hasT: discard real.pvg_paint_translate(p, cfloat(n.tx), cfloat(n.ty))
  if n.hasS: discard real.pvg_paint_scale(p, cfloat(n.sc))
  if n.rot != 0: discard real.pvg_paint_rotate(p, cfloat(n.rot))
  if n.opacity != 255: discard real.pvg_paint_set_opacity(p, uint8(n.opacity))
  p

proc renderRgba*(root: Node, w, h: int): seq[byte] =
  ## Rasterises with PureVG's software canvas (pvg_engine_init must have been called).
  result = newSeq[byte](w * h * 4)   # drawn into directly, no second copy of the image
  let canvas = real.pvg_swcanvas_create(real.PVG_ENGINE_OPTION_DEFAULT)
  discard real.pvg_swcanvas_set_target(canvas, cast[ptr uint32](addr result[0]), uint32(w), uint32(w), uint32(h), real.PVG_COLORSPACE_ABGR8888S)
  discard real.pvg_canvas_add(canvas, toReal(root))
  discard real.pvg_canvas_update(canvas)
  discard real.pvg_canvas_draw(canvas, true)
  discard real.pvg_canvas_sync(canvas)
  discard real.pvg_canvas_destroy(canvas)

type RenderedImage* = object
  width*, height*: int
  rgba*: seq[byte]   ## straight RGBA8 bytes, row-major

proc rasterizeScene*(content: gfx.Pvg_Paint, b: DiagramBounds, th: FlowTheme,
                     margin = 16.0, scale = 2.0): RenderedImage =
  let c = composeScene(content, b, th, margin, scale)
  RenderedImage(width: c.width, height: c.height, rgba: renderRgba(c.root, c.width, c.height))

proc renderToImage*(res: LayoutResult, th: FlowTheme = defaultTheme(),
                    margin = 16.0, scale = 2.0): RenderedImage =
  ## Rasterises the laid-out flowchart (call pvg_engine_init first).
  rasterizeScene(paintDiagram(res, th), diagramBounds(res), th, margin, scale)

proc renderToPngFile*(res: LayoutResult, path: string, th: FlowTheme = defaultTheme(),
                      margin = 16.0, scale = 2.0) =
  let img = renderToImage(res, th, margin, scale)
  writePng(path, img.rgba, img.width, img.height)
