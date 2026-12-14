//  CamImg local AI denoise pipeline (Core ML, UtNet2 Bayer).
//
//  Port of the upstream AlcedoStudio input preparation v1, verified from source:
//    - alcedo_studio/src/edit/input/ai_denoise_input.cpp
//    - alcedo_studio/src/decoders/processor/nn/utnet2_tile_loop.cpp
//    - alcedo_studio/src/include/decoders/processor/nn/utnet2_specs.hpp
//  SPDX of the reference implementation: Apache-2.0. Model weights: GPL-3.0 + CC BY 4.0.
//
//  Usage:
//    swift denoise.swift <cfa.u16> <meta.json> <out.f32> [tile] [model-dir]
//
//  The output is float32 camera RGB, area size, top row first, sensor orientation.
//  0 is the channel black level and 1 its white level, matching the upstream
//  `AssembleDenoisedPlane` value domain.
import CoreML
import Foundation

// MARK: - metadata

struct CfaMeta: Decodable {
    struct Levels: Decodable {
        let black: Double
        let cblack: [Double]
        let maximum: Double
        let linear_max: [Double]
        let cam_mul: [Double]
    }
    struct Calibration: Decodable { let camera_from_xyz: [Double] }
    let width: Int
    let height: Int
    let filters: UInt32
    let levels: Levels
    let calibration: Calibration?
}

// MARK: - exposure curve (input preparation v1)

struct InputCurve {
    var gain = 1.0
    var shoulder = 0.0
    var tailSlope = 1.0

    var isIdentity: Bool { gain == 1.0 }

    func apply(_ x: Double) -> Double {
        if isIdentity { return x }
        let kneeX = 0.5 / gain
        if x <= kneeX { return gain * x }
        if x <= 1.0 { return 0.5 + shoulder * log1p(gain * (x - kneeX) / shoulder) }
        return 1.0 + tailSlope * (x - 1.0)
    }

    func invert(_ y: Double) -> Double {
        if isIdentity { return y }
        let kneeX = 0.5 / gain
        if y <= 0.5 { return y / gain }
        if y <= 1.0 { return kneeX + shoulder / gain * expm1((y - 0.5) / shoulder) }
        return 1.0 + (y - 1.0) / tailSlope
    }

    static func of(gain g: Double) -> InputCurve {
        if g <= 1.0 { return InputCurve() }
        func err(_ shoulder: Double) -> Double {
            0.5 + shoulder * log1p((g - 0.5) / shoulder) - 1.0
        }
        var narrow = 0.0
        var wide = 1.0
        for _ in 0..<200 where err(wide) < 0 { narrow = wide; wide *= 2 }
        for _ in 0..<200 {
            let mid = (narrow + wide) / 2
            if mid <= narrow || mid >= wide { break }
            if err(mid) < 0 { narrow = mid } else { wide = mid }
        }
        return InputCurve(gain: g, shoulder: wide,
                          tailSlope: g / (1.0 + (g - 0.5) / wide))
    }

    static func forMeans(_ means: [Double]) -> InputCurve {
        let level = means.reduce(0, +) / 3
        let g = min(16.0, max(1.0, level * 16.0 <= 0.028 ? 16.0 : 0.028 / level))
        return of(gain: g)
    }
}

// MARK: - packed mosaic

struct Mosaic {
    var planes: [Float] = []  // 4 x h x w : R, G1, G2, B
    var width = 0, height = 0
    var addedTop = 0, addedLeft = 0
    var areaWidth = 0, areaHeight = 0
    var means = [0.0, 0.0, 0.0]
    var curve = InputCurve()
}

func librawFC(_ filters: UInt32, _ row: Int, _ col: Int) -> Int {
    let shift = UInt32((((row << 1) & 14) + (col & 1)) << 1)
    return Int((filters >> shift) & 3)
}

func reflect(_ e: Int, _ added: Int, _ length: Int) -> Int {
    var a = e - added
    if a < 0 { a = -a } else if a >= length { a = 2 * (length - 1) - a }
    return max(0, min(length - 1, a))
}

func packMosaic(_ cfa: [UInt16], _ meta: CfaMeta) throws -> Mosaic {
    var mosaic = Mosaic()
    mosaic.areaWidth = meta.width
    mosaic.areaHeight = meta.height
    guard meta.width >= 2, meta.height >= 2,
          cfa.count >= meta.width * meta.height else {
        throw NSError(domain: "denoise", code: 1, userInfo: [NSLocalizedDescriptionKey: "CFA too small"])
    }
    var redY = -1, redX = -1
    for dy in 0..<2 {
        for dx in 0..<2 where librawFC(meta.filters, dy, dx) == 0 {
            redY = dy; redX = dx
        }
    }
    guard redY >= 0 else {
        throw NSError(domain: "denoise", code: 2, userInfo: [NSLocalizedDescriptionKey: "no red CFA position"])
    }
    mosaic.addedTop = redY
    mosaic.addedLeft = redX
    let eH = meta.height + redY + (meta.height + redY) % 2
    let eW = meta.width + redX + (meta.width + redX) % 2
    mosaic.height = eH / 2
    mosaic.width = eW / 2
    let plane = mosaic.width * mosaic.height
    mosaic.planes = [Float](repeating: 0, count: 4 * plane)

    let maximum = meta.levels.maximum
    let blacks = (0..<4).map { meta.levels.black + meta.levels.cblack[$0] }
    var sums = [0.0, 0.0, 0.0]
    var counts = [0.0, 0.0, 0.0]
    for py in 0..<mosaic.height {
        for dy in 0..<2 {
            let ey = 2 * py + dy
            let ay = reflect(ey, mosaic.addedTop, meta.height)
            let areaRow = ey - mosaic.addedTop == ay
            for px in 0..<mosaic.width {
                for dx in 0..<2 {
                    let ex = 2 * px + dx
                    let ax = reflect(ex, mosaic.addedLeft, meta.width)
                    let color = librawFC(meta.filters, ay, ax)
                    let sample = Float(cfa[ay * meta.width + ax])
                    let range = maximum - blacks[color]
                    guard range > 0 else {
                        throw NSError(domain: "denoise", code: 3, userInfo: [NSLocalizedDescriptionKey: "white level <= black"])
                    }
                    let value = Float((Double(sample) - blacks[color]) / range)
                    let channel = 2 * dy + dx
                    mosaic.planes[channel * plane + py * mosaic.width + px] = value
                    if areaRow && ex - mosaic.addedLeft == ax {
                        let c = channel == 0 ? 0 : (channel == 3 ? 2 : 1)
                        sums[c] += Double(value)
                        counts[c] += 1
                    }
                }
            }
        }
    }
    mosaic.means = zip(sums, counts).map { $1 > 0 ? $0 / $1 : 0 }
    return mosaic
}

func applyCurve(_ mosaic: inout Mosaic) {
    if mosaic.curve.isIdentity { return }
    let plane = mosaic.width * mosaic.height
    var sums = [0.0, 0.0, 0.0]
    var counts = [0.0, 0.0, 0.0]
    for py in 0..<mosaic.height {
        for channel in 0..<4 {
            let ay = 2 * py + channel / 2 - mosaic.addedTop
            let areaRow = ay >= 0 && ay < mosaic.areaHeight
            let c = channel == 0 ? 0 : (channel == 3 ? 2 : 1)
            for px in 0..<mosaic.width {
                let i = channel * plane + py * mosaic.width + px
                let v = Float(mosaic.curve.apply(Double(mosaic.planes[i])))
                mosaic.planes[i] = v
                let ax = 2 * px + channel % 2 - mosaic.addedLeft
                if areaRow && ax >= 0 && ax < mosaic.areaWidth {
                    sums[c] += Double(v)
                    counts[c] += 1
                }
            }
        }
    }
    mosaic.means = zip(sums, counts).map { $1 > 0 ? $0 / $1 : 0 }
}

// MARK: - tile planning (PlanOverlapAxis / PlanOverlapTiles)

struct AxisTile { var inputStart = 0, inputSize = 0, keepStart = 0, keepEnd = 0 }
struct PackedRect { var x = 0, y = 0, width = 0, height = 0 }
struct OverlapTile { var input = PackedRect(), kept = PackedRect() }

func planAxis(_ length: Int, _ tile: Int, _ overlap: Int, _ alignment: Int) throws -> [AxisTile] {
    guard length > 0, alignment > 0, tile % alignment == 0,
          overlap >= 0, overlap % alignment == 0, tile > 2 * overlap else {
        throw NSError(domain: "denoise", code: 4, userInfo: [NSLocalizedDescriptionKey: "bad tile plan"])
    }
    let roundUp = { (v: Int) in ((v + alignment - 1) / alignment) * alignment }
    if length <= tile {
        return [AxisTile(inputStart: 0, inputSize: roundUp(length), keepStart: 0, keepEnd: length)]
    }
    let kept = tile - 2 * overlap
    let count = 1 + (length - tile + kept - 1) / kept
    var tiles = [AxisTile(inputStart: 0, inputSize: tile, keepStart: 0, keepEnd: tile - overlap)]
    if count > 2 {
        for index in 1..<(count - 1) {
            let start = tile - overlap + (index - 1) * kept
            tiles.append(AxisTile(inputStart: start - overlap, inputSize: tile,
                                  keepStart: start, keepEnd: start + kept))
        }
    }
    let keepStart = tiles[tiles.count - 1].keepEnd
    let lastInput = keepStart - overlap
    tiles.append(AxisTile(inputStart: lastInput, inputSize: roundUp(length - lastInput),
                          keepStart: keepStart, keepEnd: length))
    return tiles
}

func planTiles(_ w: Int, _ h: Int, _ tile: Int) throws -> [OverlapTile] {
    let rows = try planAxis(h, tile, 96, 16)
    let cols = try planAxis(w, tile, 96, 16)
    var out: [OverlapTile] = []
    for r in rows {
        for c in cols {
            var t = OverlapTile()
            t.input = PackedRect(x: c.inputStart, y: r.inputStart,
                                 width: c.inputSize, height: r.inputSize)
            t.kept = PackedRect(x: c.keepStart, y: r.keepStart,
                                width: c.keepEnd - c.keepStart,
                                height: r.keepEnd - r.keepStart)
            out.append(t)
        }
    }
    return out
}

// MARK: - Core ML

func multiArray(_ values: [Float], _ shape: [Int]) throws -> MLMultiArray {
    let a = try MLMultiArray(shape: shape as [NSNumber], dataType: .float32)
    values.withUnsafeBufferPointer { src in
        a.dataPointer.copyMemory(from: src.baseAddress!, byteCount: values.count * 4)
    }
    return a
}

func readFloats(_ a: MLMultiArray) -> (shape: [Int], values: [Float]) {
    let shape = a.shape.map { $0.intValue }
    let count = shape.reduce(1, *)
    var values = [Float](repeating: 0, count: count)
    // Raw-pointer reads crash for some Core ML outputs; the subscript walks the
    // MLMultiArray's own strides and is the only safe portable path here.
    for i in 0..<count { values[i] = a[i].floatValue }
    return (shape, values)
}

func copyTileInput(_ mosaic: Mosaic, _ tile: PackedRect) -> [Float] {
    let plane = mosaic.width * mosaic.height
    let tilePlane = tile.width * tile.height
    var input = [Float](repeating: 0, count: 4 * tilePlane)
    let insideW = min(tile.width, mosaic.width - tile.x)
    for c in 0..<4 {
        for row in 0..<tile.height {
            var sy = tile.y + row
            if sy >= mosaic.height { sy = 2 * (mosaic.height - 1) - sy }
            let srcBase = c * plane + sy * mosaic.width
            let dstBase = c * tilePlane + row * tile.width
            for x in 0..<insideW { input[dstBase + x] = mosaic.planes[srcBase + tile.x + x] }
            for x in insideW..<tile.width {
                input[dstBase + x] = mosaic.planes[srcBase + 2 * (mosaic.width - 1) - (tile.x + x)]
            }
        }
    }
    return input
}

// MARK: - 3x3 helpers

func invert3(_ m: [Double]) throws -> [Double] {
    let a = [
        [m[0], m[1], m[2]],
        [m[3], m[4], m[5]],
        [m[6], m[7], m[8]],
    ]
    let det = a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1])
            - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0])
            + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0])
    guard abs(det) > 1e-12 else { throw NSError(domain: "denoise", code: 5, userInfo: [NSLocalizedDescriptionKey: "singular camera matrix"]) }
    let invDet = 1.0 / det
    var b = [[Double]](repeating: [Double](repeating: 0, count: 3), count: 3)
    for i in 0..<3 {
        for j in 0..<3 {
            let r = (i + 1) % 3, s = (i + 2) % 3
            let rr = (j + 1) % 3, ss = (j + 2) % 3
            b[j][i] = ((a[r][rr] * a[s][ss]) - (a[r][ss] * a[s][rr])) * invDet
            if (i + j) % 2 == 1 { b[j][i] = -b[j][i] }
        }
    }
    return [b[0][0], b[0][1], b[0][2], b[1][0], b[1][1], b[1][2], b[2][0], b[2][1], b[2][2]]
}

let xyzToRec2020 = [
    1.71666343, -0.35567332, -0.25336809,
    -0.66667384, 1.61645574, 0.0157683,
    0.01764248, -0.04277698, 0.94224328,
]

func gainWeights(_ cameraFromXyz: [Double]) throws -> [Double] {
    let xyzFromCamera = try invert3(cameraFromXyz)
    var weights = [0.0, 0.0, 0.0]
    for c in 0..<3 {
        for r in 0..<3 {
            var v = 0.0
            for k in 0..<3 {
                v += xyzToRec2020[r * 3 + k] * xyzFromCamera[k * 3 + c]
            }
            weights[c] += v
        }
    }
    return weights
}

// MARK: - pipeline

let args = CommandLine.arguments
guard args.count >= 4 else {
    FileHandle.standardError.write("usage: denoise <cfa.u16> <meta.json> <out.f32> [tile] [model-dir]\n".data(using: .utf8)!)
    exit(2)
}
let cfaPath = args[1]
let metaPath = args[2]
let outPath = args[3]
let tileSize = args.count > 4 ? Int(args[4]) ?? 1024 : 1024
let modelDir = args.count > 5 ? args[5]
    : (NSHomeDirectory() + "/Library/Containers/com.camimg.camimg/Data/Library/Application Support/CamImg/models")

func fail(_ text: String) -> Never {
    FileHandle.standardError.write((text + "\n").data(using: .utf8)!)
    exit(1)
}

do {
    let metaData = try Data(contentsOf: URL(fileURLWithPath: metaPath))
    let meta = try JSONDecoder().decode(CfaMeta.self, from: metaData)
    let raw = try Data(contentsOf: URL(fileURLWithPath: cfaPath))
    guard raw.count == meta.width * meta.height * 2 else { fail("CFA byte count mismatch") }
    var cfa = [UInt16](repeating: 0, count: meta.width * meta.height)
    raw.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
        let u16 = p.bindMemory(to: UInt16.self)
        for i in 0..<cfa.count { cfa[i] = UInt16(littleEndian: u16[i]) }
    }

    var mosaic = try packMosaic(cfa, meta)
    mosaic.curve = InputCurve.forMeans(mosaic.means)
    applyCurve(&mosaic)

    let config = MLModelConfiguration()
    config.computeUnits = .cpuOnly
    let modelURL = URL(fileURLWithPath: "\(modelDir)/utnet2_\(tileSize).mlmodelc")
    let model = try MLModel(contentsOf: modelURL, configuration: config)
    guard let outputName = model.modelDescription.outputDescriptionsByName.keys.first else {
        fail("model has no output")
    }
    guard let inputName = model.modelDescription.inputDescriptionsByName.keys.first else {
        fail("model has no input")
    }

    let outW = mosaic.width * 2
    let outH = mosaic.height * 2
    let plane = outW * outH
    var output = [Float](repeating: 0, count: 3 * plane)
    let tiles = try planTiles(mosaic.width, mosaic.height, tileSize)
    var outSums = [0.0, 0.0, 0.0]
    var outCount = 0.0

    for (index, t) in tiles.enumerated() {
        // The upstream planner shrinks the last tile to a multiple of 16, which keeps the
        // pooling grid aligned but needs one Core ML session per size. Our converted models
        // are fixed-shape, so reflect-pad the border tile to the full tile instead. copyTileInput
        // already reflects out-of-image coordinates; `kept` still covers each pixel once.
        var tileRect = t.input
        tileRect.width = tileSize
        tileRect.height = tileSize
        let input = copyTileInput(mosaic, tileRect)
        let inputArray = try multiArray(input, [1, 4, tileRect.height, tileRect.width])
        let provider = try MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(multiArray: inputArray)])
        let prediction = try model.prediction(from: provider)
        guard let result = prediction.featureValue(for: outputName)?.multiArrayValue else {
            fail("model returned no multiarray at \(outputName)")
        }
        let (shape, values) = readFloats(result)
        guard shape == [1, 3, tileRect.height * 2, tileRect.width * 2] else {
            fail("unexpected output shape \(shape)")
        }
        let scale: Float = 170.34384
        let sx = 2 * (t.kept.x - t.input.x)
        let sy = 2 * (t.kept.y - t.input.y)
        let tileOutPlane = (tileRect.width * 2) * (tileRect.height * 2)
        for c in 0..<3 {
            let srcPlane = c * tileOutPlane
            let dstPlane = c * plane
            for y in 0..<t.kept.height {
                let src = srcPlane + (sy + y) * (tileRect.width * 2) + sx
                let dst = dstPlane + (2 * t.kept.y + y) * outW + 2 * t.kept.x
                for x in 0..<(t.kept.width * 2) {
                    let v = values[src + x] * scale
                    output[dst + x] = v
                    outSums[c] += Double(v)
                }
            }
        }
        outCount += Double(t.kept.width * 2 * t.kept.height * 2)
        if (index + 1) % 8 == 0 {
            FileHandle.standardError.write("tile \(index + 1)/\(tiles.count)\n".data(using: .utf8)!)
        }
    }

    guard let matrix = meta.calibration?.camera_from_xyz, matrix.count == 9 else {
        fail("metadata has no camera_from_xyz matrix")
    }
    let weights = try gainWeights(matrix)
    let outMeans = outSums.map { $0 / outCount }
    var inW = 0.0, outWgt = 0.0
    for c in 0..<3 { inW += weights[c] * mosaic.means[c]; outWgt += weights[c] * outMeans[c] }
    let gain = inW / outWgt
    guard gain.isFinite && gain > 0 else { fail("bad gain match factor") }

    let blacks = (0..<4).map { meta.levels.black + meta.levels.cblack[$0] }
    var reduced = [Float](repeating: 0, count: meta.width * meta.height * 3)
    for y in 0..<meta.height {
        let oy = y + mosaic.addedTop
        for x in 0..<meta.width {
            let ox = x + mosaic.addedLeft
            for c in 0..<3 {
                let v = Double(output[c * plane + oy * outW + ox])
                let range = meta.levels.maximum - blacks[c]
                let white = meta.levels.linear_max[c] - blacks[c]
                reduced[(y * meta.width + x) * 3 + c] = Float(mosaic.curve.invert(gain * v) * range / white)
            }
        }
    }

    var bytes = [UInt8](repeating: 0, count: reduced.count * 4)
    for i in 0..<reduced.count {
        let bits = reduced[i].bitPattern
        for b in 0..<4 { bytes[i * 4 + b] = UInt8((bits >> (8 * b)) & 0xff) }
    }
    try Data(bytes).write(to: URL(fileURLWithPath: outPath))
    FileHandle.standardError.write("done: \(meta.width)x\(meta.height), gain=\(gain), tiles=\(tiles.count)\n".data(using: .utf8)!)
} catch {
    fail("denoise failed: \(error.localizedDescription)")
}
