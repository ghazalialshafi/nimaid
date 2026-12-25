## Dependency-free PNG writer: adaptive filters + DEFLATE (real compression), optional palette mode.
import deflate, quant

type CrcTables = array[8, array[256, uint32]]

proc crcTables(): CrcTables =
  ## Slicing-by-8 tables.
  for n in 0 .. 255:
    var c = uint32(n)
    for _ in 0 .. 7:
      c = if (c and 1'u32) != 0: 0xEDB88320'u32 xor (c shr 1) else: c shr 1
    result[0][n] = c
  for t in 1 .. 7:
    for n in 0 .. 255:
      let c = result[t - 1][n]
      result[t][n] = result[0][int(c and 0xFF)] xor (c shr 8)

const crcT = crcTables()

proc crc32(data: openArray[byte]): uint32 =
  var c = 0xFFFFFFFF'u32
  var i = 0
  while i + 8 <= data.len:
    let lo = c xor (uint32(data[i]) or (uint32(data[i+1]) shl 8) or (uint32(data[i+2]) shl 16) or (uint32(data[i+3]) shl 24))
    c = crcT[7][int(lo and 0xFF)] xor crcT[6][int((lo shr 8) and 0xFF)] xor
        crcT[5][int((lo shr 16) and 0xFF)] xor crcT[4][int(lo shr 24)] xor
        crcT[3][int(data[i+4])] xor crcT[2][int(data[i+5])] xor
        crcT[1][int(data[i+6])] xor crcT[0][int(data[i+7])]
    i += 8
  while i < data.len:
    c = crcT[0][int((c xor uint32(data[i])) and 0xFF)] xor (c shr 8)
    inc i
  c xor 0xFFFFFFFF'u32

proc be32(v: uint32): array[4, byte] =
  [byte(v shr 24), byte(v shr 16), byte(v shr 8), byte(v)]

proc addChunk(o: var seq[byte], kind: string, data: openArray[byte]) =
  o.add be32(uint32(data.len))
  let start = o.len
  for i in 0 .. 3: o.add byte(kind[i])
  o.add data
  o.add be32(crc32(o.toOpenArray(start, o.high)))

type Bytes = ptr UncheckedArray[uint8]

{.push checks: off.}
template filterLoop(first, rest: untyped) =
  ## Writes one filtered row and sums |signed residual|, giving up once `limit` is reached.
  var i {.inject.} = 0
  while i < bpp:
    let v = first
    dst[i] = v
    result += int(min(v, 0'u8 - v))
    inc i
  while i < stride:
    let stop = min(stride, i + 256)
    var s = 0'u32
    for j in i ..< stop:
      let i {.inject.} = j
      let v = rest
      dst[i] = v
      s += uint32(min(v, 0'u8 - v))
    result += int(s)
    i = stop
    if result >= limit: return

proc paeth(a, b, c: int): uint8 {.inline.} =
  let pa = abs(b - c)
  let pb = abs(a - c)
  let pc = abs(a + b - c - c)
  uint8(if pa <= pb and pa <= pc: a elif pb <= pc: b else: c)

proc filterRow(k: int, row, up, dst: Bytes, stride, bpp, limit: int): int =
  case k
  of 0: filterLoop(row[i], row[i])
  of 1: filterLoop(row[i], row[i] - row[i - bpp])
  of 2: filterLoop(row[i] - up[i], row[i] - up[i])
  of 3: filterLoop(row[i] - (up[i] shr 1),
                   row[i] - uint8((uint32(row[i - bpp]) + uint32(up[i])) shr 1))
  else: filterLoop(row[i] - up[i],
                   row[i] - paeth(int(row[i - bpp]), int(up[i]), int(up[i - bpp])))

proc allZero(p: Bytes, n: int): bool =
  for i in 0 ..< n:
    if p[i] != 0: return false
  true

proc filterImage(rows: openArray[byte], stride, height, bpp: int): seq[byte] =
  result = newSeq[byte](height * (stride + 1))
  if stride == 0 or height == 0: return
  var zero = newSeq[byte](stride)
  var best = newSeq[byte](stride)
  var cand = newSeq[byte](stride)
  let src = cast[Bytes](unsafeAddr rows[0])
  for y in 0 ..< height:
    let row = cast[Bytes](addr src[y * stride])
    let up = if y > 0: cast[Bytes](addr src[(y - 1) * stride]) else: cast[Bytes](addr zero[0])
    let at = y * (stride + 1)
    # A repeated row (most of a diagram) filters to all zeros: no need to try anything.
    if y > 0 and equalMem(row, up, stride):
      result[at] = if allZero(row, stride): 0'u8 else: 2'u8
      continue
    var bestK = 0
    var bestScore = high(int)
    for k in 0 .. 4:
      let score = filterRow(k, row, up, cast[Bytes](addr cand[0]), stride, bpp, bestScore)
      if score < bestScore:
        bestScore = score
        bestK = k
        swap(best, cand)
        if score == 0: break
    result[at] = byte(bestK)
    copyMem(addr result[at + 1], addr best[0], stride)
{.pop.}

proc encodePng*(rgba: openArray[byte], width, height: int, colors = 0): seq[byte] =
  ## Truecolour RGBA (colors = 0) or palette (colors = 2..256) PNG with adaptive filtering + DEFLATE.
  doAssert rgba.len == width * height * 4
  result = @[137'u8, 80, 78, 71, 13, 10, 26, 10]
  var bpp = 4
  var ihdr: seq[byte]
  ihdr.add be32(uint32(width)); ihdr.add be32(uint32(height))
  var pal: Palette
  if colors >= 2:
    pal = quantize(rgba, width, height, colors)
    bpp = 1
    ihdr.add [8'u8, 3, 0, 0, 0]
  else:
    ihdr.add [8'u8, 6, 0, 0, 0]
  result.addChunk("IHDR", ihdr)
  if colors >= 2:
    var plte: seq[byte]
    for c in pal.colors: plte.add [c[0], c[1], c[2]]
    result.addChunk("PLTE", plte)
    if pal.hasAlpha: result.addChunk("tRNS", [0'u8])
  let stride = width * bpp
  let raw = if colors >= 2: filterImage(pal.indices, stride, height, bpp)
            else: filterImage(rgba, stride, height, bpp)
  result.addChunk("IDAT", zlibCompress(raw))
  result.addChunk("IEND", newSeq[byte]())

proc writePng*(path: string, rgba: openArray[byte], width, height: int, colors = 0) =
  let data = encodePng(rgba, width, height, colors)
  let f = open(path, fmWrite)
  defer: f.close()
  if data.len > 0: discard f.writeBuffer(unsafeAddr data[0], data.len)
