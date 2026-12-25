## Median-cut colour quantiser (diagram images have few distinct colours, so it works on unique colours).
import std/tables

type
  Rgb = array[3, int]
  Palette* = object
    colors*: seq[array[3, uint8]]
    indices*: seq[byte]
    hasAlpha*: bool         ## index 0 reserved for transparent pixels when true

proc quantize*(rgba: openArray[byte], w, h: int, maxColors: int): Palette =
  let mc = max(2, min(256, maxColors))
  var counts = initTable[uint32, int]()
  var anyAlpha = false
  var runKey = 0'u32
  var runLen = 0      # count runs, so the table is touched once per colour change
  for p in 0 ..< w * h:
    let a = rgba[p * 4 + 3]
    if a < 128:
      anyAlpha = true
      continue
    let key = (uint32(rgba[p * 4]) shl 16) or (uint32(rgba[p * 4 + 1]) shl 8) or uint32(rgba[p * 4 + 2])
    if runLen > 0 and key != runKey:
      counts.mgetOrPut(runKey, 0) += runLen
      runLen = 0
    runKey = key
    inc runLen
  if runLen > 0: counts.mgetOrPut(runKey, 0) += runLen
  result.hasAlpha = anyAlpha
  let budget = if anyAlpha: mc - 1 else: mc
  type Box = object
    cols: seq[(uint32, int)]
    range, ch: int        ## widest channel, measured once when the box is made
  var boxes: seq[Box]
  var all: seq[(uint32, int)]
  for k, v in counts: all.add (k, v)
  proc chan(c: uint32, ch: int): int = int((c shr (16 - 8 * ch)) and 0xFF)
  proc makeBox(cols: sink seq[(uint32, int)]): Box =
    var lo = [255, 255, 255]
    var hi = [0, 0, 0]
    for (c, _) in cols:
      for ch in 0 .. 2:
        lo[ch] = min(lo[ch], chan(c, ch))
        hi[ch] = max(hi[ch], chan(c, ch))
    if cols.len >= 2:
      for ch in 0 .. 2:
        if hi[ch] - lo[ch] > result.range:
          result.range = hi[ch] - lo[ch]
          result.ch = ch
    result.cols = cols
  proc sortByChannel(cols: seq[(uint32, int)], ch: int): seq[(uint32, int)] =
    ## Stable counting sort.
    var at: array[256, int]
    for (c, _) in cols: inc at[chan(c, ch)]
    var total = 0
    for v in at.mitems:
      let n = v
      v = total
      total += n
    result = newSeq[(uint32, int)](cols.len)
    for e in cols:
      let v = chan(e[0], ch)
      result[at[v]] = e
      inc at[v]
  boxes.add makeBox(all)
  while boxes.len < budget:
    # split the box with the widest channel range among boxes with > 1 colour
    var bi = -1
    var bestRange = 0
    for i in 0 ..< boxes.len:
      if boxes[i].range > bestRange:
        bestRange = boxes[i].range
        bi = i
    if bi < 0: break
    let cols = sortByChannel(boxes[bi].cols, boxes[bi].ch)
    var total = 0
    for (_, n) in cols: total += n
    var acc = 0
    var cut = 1
    for i, (_, n) in cols:
      acc += n
      if acc * 2 >= total:
        cut = max(1, min(cols.len - 1, i + 1))
        break
    boxes[bi] = makeBox(cols[0 ..< cut])
    boxes.add makeBox(cols[cut .. ^1])
  if anyAlpha: result.colors.add [0'u8, 0, 0]
  var lookup = initTable[uint32, byte]()
  for bi, b in boxes:
    var sr, sg, sb, tot = 0
    for (c, n) in b.cols:
      sr += chan(c, 0) * n
      sg += chan(c, 1) * n
      sb += chan(c, 2) * n
      tot += n
    let idx = byte(result.colors.len)
    if tot == 0: tot = 1
    result.colors.add [uint8(sr div tot), uint8(sg div tot), uint8(sb div tot)]
    for (c, _) in b.cols: lookup[c] = idx
  result.indices = newSeq[byte](w * h)
  var lastKey = high(uint32)
  var lastIdx = 0'u8
  for p in 0 ..< w * h:
    if rgba[p * 4 + 3] < 128:
      result.indices[p] = 0
    else:
      let key = (uint32(rgba[p * 4]) shl 16) or (uint32(rgba[p * 4 + 1]) shl 8) or uint32(rgba[p * 4 + 2])
      if key != lastKey:
        lastKey = key
        lastIdx = lookup[key]
      result.indices[p] = lastIdx
