## Colour emoji from Noto Color Emoji (OpenType-SVG): cmap + GSUB ligatures -> per-glyph standalone SVG.
import std/[tables, strutils, unicode, algorithm]
import inflate
import private/labelpictures

type
  Lig = object
    comps: seq[int]
    glyph: int

  EmojiFont = ref object
    d: string                             ## whole font, when it was given as data
    path: string                          ## else the file that glyph documents are read from
    cmapGroups: seq[(int, int, int)]       ## startChar, endChar, startGid
    svgEntries: seq[(int, int, int, int)]  ## startGid, endGid, offset, length (absolute)
    ligs: Table[int, seq[Lig]]
    docCache: Table[int, string]           ## entry index -> decompressed svg doc
    svgCache: Table[int, string]
    idCache: Table[int, Table[string, int]]  ## entry index -> id -> first position of id="..."

var gFont: EmojiFont = nil
var gPending = ""   ## font file to read on the first text that may need it
let noSvg = ""

proc u16(d: string, o: int): int = (int(d[o]) shl 8) or int(d[o + 1])
proc u32(d: string, o: int): int = (u16(d, o) shl 16) or u16(d, o + 2)

proc coverage(d: string, o: int): seq[int] =
  ## glyph ids in coverage-index order
  let fmt = u16(d, o)
  let n = u16(d, o + 2)
  if fmt == 1:
    for i in 0 ..< n: result.add u16(d, o + 4 + 2 * i)
  else:
    for i in 0 ..< n:
      let s = u16(d, o + 4 + 6 * i)
      let e = u16(d, o + 6 + 6 * i)
      for g in s .. e: result.add g

proc parseLigSubtable(f: EmojiFont, d: string, o: int) =
  let cov = coverage(d, o + u16(d, o + 2))
  let setCount = u16(d, o + 4)
  for si in 0 ..< setCount:
    let setOff = o + u16(d, o + 6 + 2 * si)
    let first = cov[si]
    let ligCount = u16(d, setOff)
    for li in 0 ..< ligCount:
      let lo = setOff + u16(d, setOff + 2 + 2 * li)
      let lg = u16(d, lo)
      let cc = u16(d, lo + 2)
      var comps = @[first]
      for k in 0 ..< cc - 1: comps.add u16(d, lo + 4 + 2 * k)
      f.ligs.mgetOrPut(first, @[]).add Lig(comps: comps, glyph: lg)

proc unloadEmojiFont*() =
  ## disable colour emoji again
  gFont = nil
  gPending = ""

proc slice(s: string, first, last: int): string =
  ## substr without zeroing the result before overwriting it.
  let a = max(first, 0)
  let n = max(0, min(last, s.high) - a + 1)
  when declared(newStringUninit):
    result = newStringUninit(n)
  else:
    result = newString(n)
  if n > 0: copyMem(addr result[0], unsafeAddr s[a], n)

proc bytesAt(f: EmojiFont, off, len: int): string =
  ## `len` bytes of the font at `off` (fewer if the font ends first).
  if f.path.len == 0:
    return f.d.slice(off, off + len - 1)
  var file: File
  if not open(file, f.path): raise newException(IOError, "cannot open " & f.path)
  defer: file.close()
  let n = max(0, min(len, int(file.getFileSize()) - off))
  result = newString(n)
  if n > 0:
    file.setFilePos(off)
    if file.readBuffer(addr result[0], n) != n: raise newException(IOError, "short read in " & f.path)

proc parseEmojiFont(f: EmojiFont): bool =
  ## Reads only the directory, cmap, ligatures and the SVG document index.
  let head = f.bytesAt(0, 12)
  let count = u16(head, 4)
  let dir = f.bytesAt(12, 16 * count)
  var tables = initTable[string, (int, int)]()
  for i in 0 ..< count:
    let r = 16 * i
    tables[dir.substr(r, r + 3)] = (u32(dir, r + 8), u32(dir, r + 12))
  if "cmap" notin tables or "SVG " notin tables: return false
  # cmap: prefer format 12
  block:
    let (off, len) = tables["cmap"]
    let d = f.bytesAt(off, len)
    for i in 0 ..< u16(d, 2):
      let so = u32(d, 4 + 8 * i + 4)
      if u16(d, so) == 12:
        for g in 0 ..< u32(d, so + 12):
          let q = so + 16 + 12 * g
          f.cmapGroups.add (u32(d, q), u32(d, q + 4), u32(d, q + 8))
        break
  # SVG table
  block:
    let so = tables["SVG "][0]
    let listOff = so + u32(f.bytesAt(so, 10), 2)
    let n = u16(f.bytesAt(listOff, 2), 0)
    let d = f.bytesAt(listOff + 2, 12 * n)
    for i in 0 ..< n:
      let r = 12 * i
      f.svgEntries.add (u16(d, r), u16(d, r + 2), listOff + u32(d, r + 4), u32(d, r + 8))
  # GSUB ligatures
  if "GSUB" in tables:
    let (off, len) = tables["GSUB"]
    let d = f.bytesAt(off, len)
    let lookupList = u16(d, 8)
    for li in 0 ..< u16(d, lookupList):
      let lo = lookupList + u16(d, lookupList + 2 + 2 * li)
      let typ = u16(d, lo)
      for si in 0 ..< u16(d, lo + 4):
        let sub = lo + u16(d, lo + 6 + 2 * si)
        if typ == 4: f.parseLigSubtable(d, sub)
        elif typ == 7 and u16(d, sub + 2) == 4: f.parseLigSubtable(d, sub + u32(d, sub + 4))
  true

proc loadEmojiFontData*(d: sink string): bool =
  gPending = ""
  let f = EmojiFont(d: d)
  if not f.parseEmojiFont(): return false
  gFont = f
  true

proc loadEmojiFont*(path: string): bool =
  ## Reads just the index tables; glyph documents are read from the file when first drawn.
  gPending = ""
  if path.len == 0: return false
  let f = EmojiFont(path: path)
  try:
    if not f.parseEmojiFont(): return false
  except IOError: return false
  gFont = f
  true

proc useEmojiFont*(path: string) =
  ## Like loadEmojiFont, but reads the (large) file only once some text could contain an emoji.
  gPending = path

proc loadPending() =
  if gPending.len > 0:
    let path = gPending
    gPending = ""
    discard loadEmojiFont(path)

proc emojiReady*(): bool =
  loadPending()
  not gFont.isNil

proc gidOf(f: EmojiFont, cp: int): int =
  var lo = 0
  var hi = f.cmapGroups.len - 1
  while lo <= hi:
    let m = (lo + hi) div 2
    let (s, e, g) = f.cmapGroups[m]
    if cp < s: hi = m - 1
    elif cp > e: lo = m + 1
    else: return g + (cp - s)
  0

const bmpEmojiPresentation = [0x231A, 0x231B, 0x23E9, 0x23EA, 0x23EB, 0x23EC, 0x23F0, 0x23F3, 0x25FD, 0x25FE,
  0x2614, 0x2615, 0x267F, 0x2693, 0x26A1, 0x26AA, 0x26AB, 0x26BD, 0x26BE, 0x26C4, 0x26C5, 0x26CE, 0x26D4,
  0x26EA, 0x26F2, 0x26F3, 0x26F5, 0x26FA, 0x26FD, 0x2705, 0x270A, 0x270B, 0x2728, 0x274C, 0x274E, 0x2753,
  0x2754, 0x2755, 0x2757, 0x2795, 0x2796, 0x2797, 0x27B0, 0x27BF, 0x2B1B, 0x2B1C, 0x2B50, 0x2B55]

proc isEmojiBase(f: EmojiFont, cp: int, vs16: bool): bool =
  if cp < 0xA9 or f.gidOf(cp) == 0: return false
  if cp >= 0x1F000: return true
  if cp in 0x2648 .. 0x2653: return true
  if cp in bmpEmojiPresentation: return true
  vs16 and cp >= 0x203C

proc runeAt(s: string, i: int): (int, int) =
  var r: Rune
  fastRuneAt(s, i, r, false)
  var n = 1
  let b = ord(s[i])
  if b >= 0xF0: n = 4 elif b >= 0xE0: n = 3 elif b >= 0xC0: n = 2
  (int(r), n)

proc clusterAt*(text: string, i: int): int =
  ## Byte length of the emoji cluster starting at i, or 0.
  if i >= text.len: return 0
  # every emoji cluster starts with, or (keycaps) continues with, a non-ASCII byte
  if ord(text[i]) < 0x80 and (i + 1 >= text.len or ord(text[i + 1]) < 0x80): return 0
  loadPending()
  if gFont.isNil: return 0
  let f = gFont
  var (cp, n) = runeAt(text, i)
  var j = i + n
  let nextIsVs = j < text.len and runeAt(text, j)[0] == 0xFE0F
  if cp < 0x80:
    # keycap: [0-9#*] FE0F? 20E3
    if cp in {int('0') .. int('9'), int('#'), int('*')}:
      var k = j
      if k < text.len and runeAt(text, k)[0] == 0xFE0F: k += 3
      if k < text.len and runeAt(text, k)[0] == 0x20E3: return k + 3 - i
    return 0
  if cp in 0x1F1E6 .. 0x1F1FF:
    if j < text.len and runeAt(text, j)[0] in 0x1F1E6 .. 0x1F1FF: return j + 4 - i
    return 0
  if not f.isEmojiBase(cp, nextIsVs): return 0
  while true:
    if j < text.len:
      let (c2, n2) = runeAt(text, j)
      if c2 == 0xFE0F or c2 in 0x1F3FB .. 0x1F3FF or c2 in 0xE0020 .. 0xE007F:
        j += n2
        continue
      if c2 == 0x200D and j + n2 < text.len:
        let (c3, n3) = runeAt(text, j + n2)
        if f.gidOf(c3) != 0 and c3 >= 0x203C:
          j += n2 + n3
          continue
    break
  j - i

proc docFor(f: EmojiFont, gid: int): int =
  ## Index of the SVG document holding `gid` (now decompressed into docCache), or -1.
  for idx, e in f.svgEntries:
    if gid >= e[0] and gid <= e[1]:
      if idx notin f.docCache:
        try:
          let raw = f.bytesAt(e[2], e[3])
          f.docCache[idx] = (if raw.len > 2 and raw[0] == '\x1f':
                               cast[string](gunzip(raw.toOpenArrayByte(0, raw.high))) else: raw)
        except ValueError, IOError: f.docCache[idx] = ""
      return idx
  -1

proc indexIds(doc: string): Table[string, int] =
  ## One pass over the document instead of one search per referenced id.
  var eq = doc.find('=')
  while eq >= 0:
    if eq >= 2 and eq + 1 < doc.len and doc[eq + 1] == '"' and doc[eq - 1] == 'd' and doc[eq - 2] == 'i':
      let q = doc.find('"', eq + 2)
      if q < 0: break
      discard result.hasKeyOrPut(doc.substr(eq + 2, q - 1), eq - 2)
    eq = doc.find('=', eq + 1)

proc findElementEnd(doc: string, start: int): int =
  ## start points at '<' of an element; returns index just past its end (handles nesting & self-closing)
  var i = start
  var depth = 0
  while i < doc.len:
    let lt = doc.find('<', i)
    if lt < 0: return doc.len
    let gt = doc.find('>', lt)
    if gt < 0: return doc.len
    if doc[lt + 1] == '/':
      dec depth
      if depth <= 0: return gt + 1
    elif doc[gt - 1] == '/':
      if depth == 0: return gt + 1
    else: inc depth
    i = gt + 1
  doc.len

proc elementById(doc: string, ids: Table[string, int], id: string): string =
  let p = ids.getOrDefault(id, -1)
  if p < 0: return ""
  let lt = doc.rfind('<', 0, p)
  doc.slice(lt, findElementEnd(doc, lt) - 1)

proc collectRefs(doc: string, ids: Table[string, int], body: string, defs: var OrderedTable[string, string]) =
  var i = 0
  while i < body.len:
    let h = body.find('#', i)
    if h < 0: break
    var e = h + 1
    while e < body.len and (body[e].isAlphaNumeric or body[e] in {'.', '-', '_'}): inc e
    let id = body.substr(h + 1, e - 1)
    if id.len > 0 and id notin defs:
      let el = elementById(doc, ids, id)
      if el.len > 0:
        defs[id] = el
        collectRefs(doc, ids, el, defs)
    i = e

proc glyphSvg(f: EmojiFont, gid: int): string =
  if gid in f.svgCache: return f.svgCache[gid]
  let idx = f.docFor(gid)
  var res = ""
  if idx >= 0 and f.docCache[idx].len > 0:
    template doc: untyped = f.docCache[idx]
    if idx notin f.idCache: f.idCache[idx] = indexIds(doc)
    template ids: untyped = f.idCache[idx]
    var g = elementById(doc, ids, "glyph" & $gid)
    if g.len == 0 and f.svgEntries[idx][0] == f.svgEntries[idx][1]:
      let a = doc.find("<g")
      g = if a >= 0: doc.substr(a, findElementEnd(doc, a) - 1) else: ""
    if g.len > 0:
      var defs = initOrderedTable[string, string]()
      collectRefs(doc, ids, g, defs)
      var body = "<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" version=\"1.1\" viewBox=\"0 -1000 1275 1275\" width=\"1275\" height=\"1275\"><defs>"
      for _, v in defs: body.add v
      body.add "</defs>" & g & "</svg>"
      res = body
  f.svgCache[gid] = res
  res

proc clusterGlyph(f: EmojiFont, cluster: string): int =
  var gids: seq[int]
  var i = 0
  while i < cluster.len:
    let (cp, n) = runeAt(cluster, i)
    i += n
    if cp == 0xFE0F: continue
    gids.add f.gidOf(cp)
  if gids.len == 0: return 0
  # greedy ligature substitution, longest match first
  var outg: seq[int]
  var k = 0
  while k < gids.len:
    var matched = false
    if gids[k] in f.ligs:
      var cands = f.ligs[gids[k]]
      cands.sort(proc(a, b: Lig): int = cmp(b.comps.len, a.comps.len))
      for c in cands:
        if k + c.comps.len <= gids.len and gids[k ..< k + c.comps.len] == c.comps:
          outg.add c.glyph
          k += c.comps.len
          matched = true
          break
    if not matched:
      outg.add gids[k]
      inc k
  outg[0]

proc emojiSvg*(cluster: string): string =
  ## Standalone SVG (viewBox 1275x1275, baseline at y=0) for the emoji cluster, "" if unavailable.
  loadPending()
  if gFont.isNil: return noSvg
  let g = gFont.clusterGlyph(cluster)
  if g == 0: return noSvg
  gFont.glyphSvg(g)

const emojiAdvanceEm* = 1.25
const emojiHeightEm* = 1.2

labelPictureProvider = LabelPictureProvider(
  clusterLength: clusterAt, svgForCluster: emojiSvg, advanceEm: emojiAdvanceEm,
)
