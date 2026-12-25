import std/strutils
import nimaid/[sankey, treemap, radar, kanban, packet, journey, quadrant, timeline, xychart, pie, chartheme, chartkit, gantt, gitgraph, mindmap, diagrams, gfx, gif, config, sequence, detect, emoji, types, theme, flowdb,
                dagre_adapter, painter, rasteroutput, label, textmetrics, png, scenes]
import nimaid/svg except toSvg, renderMermaidToSvg
from nimaid/purevg import pvg_engine_init, pvg_engine_term
from nimaid/purevg/svgload import loadSvg
export sankey, treemap, radar, kanban, packet, journey, quadrant, timeline, xychart, pie, chartheme, chartkit, gantt, gitgraph, mindmap, diagrams, gfx, gif, config, sequence, detect, emoji, types, theme, flowdb, dagre_adapter, painter,
       rasteroutput, label, textmetrics, png
export scenes except loadMermaidFont
export svg.SvgTextMode

const nimaidVersion* = "0.6.2"

proc buildMermaidScene(text, fontPath: string, scale: float, emojiFontPath, themeName: string): Composed =
  if emojiFontPath.len > 0: useEmojiFont(emojiFontPath)
  loadMermaidFont(fontPath)
  buildMermaidSceneLoaded(text, scale, themeName)

proc renderMermaidToImage*(text, fontPath: string, scale = 2.0, emojiFontPath = "", themeName = ""): RenderedImage =
  discard pvg_engine_init(0)
  defer: discard pvg_engine_term()
  let c = buildMermaidScene(text, fontPath, scale, emojiFontPath, themeName)
  RenderedImage(width: c.width, height: c.height, rgba: renderRgba(c.root, c.width, c.height))

proc renderSequenceToImage*(text: string, th: FlowTheme = defaultTheme(), scale = 2.0): RenderedImage =
  let (scene, bounds) = sequenceScene(text, th)
  rasterizeScene(scene, bounds, th, 0.0, scale)

proc toSvg*(root: Node, w, h: int, bg: array[4, uint8],
            fontFamily = DefaultSvgFontFamily, textMode = stPaths): string =
  ## Serialize the scene and flatten embedded SVG pictures into vector shapes.
  svg.toSvgWithPictureLoader(root, w, h, fontFamily, textMode, loadSvg)

proc renderMermaidToSvg*(text, fontPath: string, emojiFontPath = "", themeName = "", svgText = false): string =
  ## Vector output (scale 1). Text is outlined (exact, font-independent) unless svgText=true (live <text>).
  ## Emoji are flattened to native paths/gradients.
  discard pvg_engine_init(0)
  defer: discard pvg_engine_term()
  let c = buildMermaidScene(text, fontPath, 1.0, emojiFontPath, themeName)
  toSvg(c.root, c.width, c.height, backgroundOf(text, themeName),
        textMode = (if svgText: stText else: stPaths))

proc renderMermaidToFile*(text, outputPath, fontPath: string, scale = 2.0, emojiFontPath = "",
                          themeName = "", colors = 0, svgText = false) =
  ## Format from the extension: .png (DEFLATE; colors=2..256 -> palette PNG), .gif, .svg
  let ext = outputPath.toLowerAscii
  if ext.endsWith(".svg"):
    writeFile(outputPath, renderMermaidToSvg(text, fontPath, emojiFontPath, themeName, svgText))
    return
  let img = renderMermaidToImage(text, fontPath, scale, emojiFontPath, themeName)
  if ext.endsWith(".gif"):
    writeGif(outputPath, img.rgba, img.width, img.height, if colors >= 2: colors else: 256)
  else:
    writePng(outputPath, img.rgba, img.width, img.height, colors)

proc renderFlowchartToPng*(chartText, outputPath: string, fontPath: string,
                           th: FlowTheme = defaultTheme(), scale = 2.0, emojiFontPath = ""): bool =
  try:
    renderMermaidToFile(chartText, outputPath, fontPath, scale, emojiFontPath)
    true
  except IOError: false
