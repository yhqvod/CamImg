import Foundation
import CoreML
import Vision
import AppKit
import FlutterMacOS

/// CamImg 的本机 AI 推理通道（macOS）。
///
/// 设计原则：这一层只做「通用推理」，不认识蒙版/降噪/语义搜索的业务。
/// 模型的输入输出名由调用方从 [modelInfo] 自省结果里挑，不在这里硬编码——
/// SAM 2.1 / UtNet2 / SigLIP2 的张量名各不相同，写死一个就等于只接一款模型。
///
/// 模型不随安装包分发（体积几百 MB、许可各异）。启动时扫两个目录：
/// 1. Bundle/Contents/Resources/AIModels  —— 「内置」验证用：用户自己放进去；
/// 2. Application Support/CamImg/models   —— 后续自建 feed 的落点。
/// 两个都没有就返回空列表，Dart 侧据此提示用户去放模型，而不是崩。
final class CoreMLInference {

  static let channel = "com.camimg.camimg/inference"

  private let messenger: FlutterBinaryMessenger
  private var models: [String: MLModel] = [:]

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
  }

  func register() {
    let channel = FlutterMethodChannel(name: Self.channel, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "DISPOSED", message: "推理通道已释放", details: nil)); return
      }
      self.handle(call, result: result)
    }
    DesktopChannels.log("INFER registered")
  }

  // MARK: - 分发

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    DesktopChannels.log("INFER call=\(call.method)")
    switch call.method {
    case "listModels": result(listModels())
    case "modelDir": result(Self.userModelDir.path)
    case "modelInfo":
      guard let id = args["id"] as? String else {
        result(Self.argError("id")); return
      }
      result(modelInfo(id: id))
    case "load":
      guard let id = args["id"] as? String, let path = args["path"] as? String else {
        result(Self.argError("id/path")); return
      }
      result(load(id: id, path: path))
    case "inferImage":
      guard let id = args["id"] as? String,
            let bytes = args["bytes"] as? FlutterStandardTypedData,
            let input = args["input"] as? String,
            let output = args["output"] as? String else {
        result(Self.argError("id/bytes/input/output")); return
      }
      result(inferImage(id: id, bytes: bytes.data, input: input, output: output))
    case "inferEmbedding":
      guard let id = args["id"] as? String,
            let bytes = args["bytes"] as? FlutterStandardTypedData,
            let input = args["input"] as? String,
            let output = args["output"] as? String else {
        result(Self.argError("id/bytes/input/output")); return
      }
      result(inferEmbedding(id: id, bytes: bytes.data, input: input, output: output))
    case "inferTensors":
      guard let id = args["id"] as? String,
            let inputs = args["inputs"] as? [String: Any],
            let outputs = args["outputs"] as? [String] else {
        result(Self.argError("id/inputs/outputs")); return
      }
      result(inferTensors(id: id, inputs: inputs, outputs: outputs))
    case "release":
      if let id = args["id"] as? String { models.removeValue(forKey: id) }
      else { models.removeAll() }
      result(true)
    default: result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - 模型发现与自省

  /// 按 id 找模型路径。优先用户目录（本机验证时放这里），再 bundle（内置）。
  private func path(for id: String) -> String? {
    let name = (id as NSString).deletingPathExtension
    let candidates = [
      Self.userModelDir.appendingPathComponent("\(name).mlmodelc"),
      Self.bundleModelDir.appendingPathComponent("\(name).mlmodelc"),
      Self.userModelDir.appendingPathComponent(id),
      Self.bundleModelDir.appendingPathComponent(id),
    ]
    return candidates.first { FileManager.default.fileExists(atPath: $0.path) }?.path
  }

  private func listModels() -> [[String: Any]] {
    var found: [String: String] = [:]
    for (dir, source) in [(Self.userModelDir, "user"), (Self.bundleModelDir, "bundle")] {
      let contents = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
      for entry in contents where entry.hasSuffix(".mlmodelc") {
        // 用户目录同名时覆盖 bundle——本机验证换模型不必改 bundle。
        found[(entry as NSString).deletingPathExtension] = source
      }
    }
    return found.keys.sorted().map { ["id": $0, "source": found[$0] ?? ""] }
  }

  /// 返回模型输入输出的名字与类型。Dart 侧据此填 infer 的 input/output，
  /// 不靠猜——猜错张量名会直接推理失败，且报错信息很难定位。
  private func modelInfo(id: String) -> [String: Any] {
    guard let model = loaded(id) else {
      return ["error": "模型未加载：\(id)"]
    }
    let desc = model.modelDescription
    let inputs = desc.inputDescriptionsByName.map { name, feature in
      ["name": name, "type": Self.typeName(feature.type)] as [String: Any]
    }
    let outputs = desc.outputDescriptionsByName.map { name, feature in
      ["name": name, "type": Self.typeName(feature.type)] as [String: Any]
    }
    return ["inputs": inputs, "outputs": outputs]
  }

  private static func typeName(_ type: MLFeatureType) -> String {
    switch type {
    case .image: return "image"
    case .multiArray: return "multiArray"
    case .dictionary: return "dictionary"
    case .string: return "string"
    case .int64: return "int64"
    case .double: return "double"
    @unknown default: return "unknown"
    }
  }

  private func loaded(_ id: String) -> MLModel? {
    if let m = models[id] { return m }
    guard let path = path(for: id) else { return nil }
    guard let url = URL(string: path) else { return nil }
    do {
      let config = MLModelConfiguration()
      // 本机验证跑 CPU 即可：神经引擎对模型结构有额外限制，先用 CPU
      // 确认模型能加载、输入输出对得上，再考虑 computeUnits 调优。
      config.computeUnits = .cpuAndGPU
      let model = try MLModel(contentsOf: url, configuration: config)
      models[id] = model
      DesktopChannels.log("INFER loaded id=\(id) path=\(path)")
      return model
    } catch {
      DesktopChannels.log("INFER load failed id=\(id) err=\(error.localizedDescription)")
      return nil
    }
  }

  private func load(id: String, path: String) -> [String: Any] {
    guard FileManager.default.fileExists(atPath: path) else {
      return ["error": "模型文件不存在：\(path)"]
    }
    guard let url = URL(string: path) else {
      return ["error": "模型路径无效：\(path)"]
    }
    do {
      let config = MLModelConfiguration()
      config.computeUnits = .cpuAndGPU
      let model = try MLModel(contentsOf: url, configuration: config)
      models[id] = model
      let desc = model.modelDescription
      return [
        "loaded": true,
        "inputs": desc.inputDescriptionsByName.keys.sorted(),
        "outputs": desc.outputDescriptionsByName.keys.sorted(),
      ]
    } catch {
      return ["error": "模型加载失败：\(error.localizedDescription)"]
    }
  }

  // MARK: - 推理

  /// 图像进、图像出：蒙版分割用。返回 PNG 字节。
  private func inferImage(id: String, bytes: Data, input: String, output: String) -> [String: Any] {
    guard let model = loaded(id) else { return ["error": "模型未加载或不存在：\(id)"] }
    guard let pixel = Self.pixelBuffer(from: bytes) else { return ["error": "输入图像解不出像素"] }
    do {
      let features = try MLDictionaryFeatureProvider(dictionary: [input: MLFeatureValue(pixelBuffer: pixel)])
      let out = try model.prediction(from: features)
      guard let value = out.featureValue(for: output) else {
        return ["error": "模型没有输出 \(output)"]
      }
      switch value.type {
      case .image:
        guard let mask = value.imageBufferValue,
              let png = Self.png(from: mask) else { return ["error": "输出图像编码失败"] }
        return ["bytes": FlutterStandardTypedData(bytes: png), "width": CVPixelBufferGetWidth(mask), "height": CVPixelBufferGetHeight(mask)]
      case .multiArray:
        // 有些分割模型输出的是二维 logits 数组，转成灰度 PNG。
        guard let array = value.multiArrayValue,
              let png = Self.grayPNG(from: array) else { return ["error": "输出数组转图失败"] }
        return ["bytes": FlutterStandardTypedData(bytes: png), "width": array.shape[2].intValue, "height": array.shape[3].intValue]
      default:
        return ["error": "输出 \(output) 不是图像或数组"]
      }
    } catch {
      DesktopChannels.log("INFER image failed id=\(id) err=\(error.localizedDescription)")
      return ["error": "推理失败：\(error.localizedDescription)"]
    }
  }

  /// 图像进、浮点向量出：语义搜索 embedding 用。
  private func inferEmbedding(id: String, bytes: Data, input: String, output: String) -> [String: Any] {
    guard let model = loaded(id) else { return ["error": "模型未加载或不存在：\(id)"] }
    guard let pixel = Self.pixelBuffer(from: bytes) else { return ["error": "输入图像解不出像素"] }
    do {
      let features = try MLDictionaryFeatureProvider(dictionary: [input: MLFeatureValue(pixelBuffer: pixel)])
      let out = try model.prediction(from: features)
      guard let value = out.featureValue(for: output), value.type == .multiArray,
            let array = value.multiArrayValue else {
        return ["error": "输出 \(output) 不是数组"]
      }
      let count = array.count
      let ptr = array.dataPointer.assumingMemoryBound(to: Float.self)
      let floats = Array(UnsafeBufferPointer(start: ptr, count: count))
      return ["vector": floats]
    } catch {
      DesktopChannels.log("INFER embedding failed id=\(id) err=\(error.localizedDescription)")
      return ["error": "推理失败：\(error.localizedDescription)"]
    }
  }

  /// 通用张量推理：多输入 → 多输出，全部是 Float32 的 `MLMultiArray`。
  ///
  /// `inferImage` 只能「一张图进、一张图出」，接不住 SAM2 的流水线：encoder
  /// 一张图出三个特征数组，decoder 再吃这三个数组加提示点；S3OD 吃 NCHW
  /// 像素出 masks + scores。这里只暴露底层能力——张量名和形状由 Dart 侧
  /// 从 `modelInfo` 自省后给出，Swift 侧不认识任何业务模型。
  private func inferTensors(id: String, inputs: [String: Any], outputs: [String]) -> [String: Any] {
    guard let model = loaded(id) else { return ["error": "模型未加载或不存在：\(id)"] }
    var features: [String: MLFeatureValue] = [:]
    for (name, raw) in inputs {
      guard let spec = raw as? [String: Any],
            let shape = spec["shape"] as? [Int],
            let typed = spec["data"] as? FlutterStandardTypedData,
            !shape.isEmpty, shape.allSatisfy({ $0 > 0 }) else {
        return ["error": "输入 \(name) 缺少 shape/data"]
      }
      let count = shape.reduce(1, *)
      guard typed.data.count == count * MemoryLayout<Float>.size else {
        return ["error": "输入 \(name) 字节数 \(typed.data.count) 与 \(shape) 不符"]
      }
      guard let array = try? MLMultiArray(
        shape: shape.map { NSNumber(value: $0) }, dataType: .float32
      ) else {
        return ["error": "输入 \(name) 分配失败"]
      }
      typed.data.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
        array.dataPointer.copyMemory(from: src.baseAddress!, byteCount: count * MemoryLayout<Float>.size)
      }
      features[name] = MLFeatureValue(multiArray: array)
    }
    do {
      let provider = try MLDictionaryFeatureProvider(dictionary: features)
      let out = try model.prediction(from: provider)
      var result: [String: Any] = [:]
      for name in outputs {
        guard let value = out.featureValue(for: name), value.type == .multiArray,
              let array = value.multiArrayValue,
              let packed = Self.pack(array) else {
          return ["error": "输出 \(name) 不是可读的 Float32 数组"]
        }
        result[name] = [
          "shape": packed.shape,
          "data": FlutterStandardTypedData(bytes: packed.data),
        ]
      }
      return result
    } catch {
      DesktopChannels.log("INFER tensors failed id=\(id) err=\(error.localizedDescription)")
      return ["error": "推理失败：\(error.localizedDescription)"]
    }
  }

  /// 按 stride 把 `MLMultiArray` 读成连续的 Float32 字节。
  /// Core ML 的数组可能带 padding，直接拷 `dataPointer` 会把填充值算进去。
  private static func pack(_ array: MLMultiArray) -> (shape: [Int], data: Data)? {
    let shape = array.shape.map { $0.intValue }
    let strides = array.strides.map { $0.intValue }
    let count = shape.reduce(1, *)
    guard count > 0, array.dataType == .float32 else { return nil }
    let src = array.dataPointer.assumingMemoryBound(to: Float.self)
    var out = [Float](repeating: 0, count: count)
    var index = [Int](repeating: 0, count: shape.count)
    for i in 0..<count {
      let offset = zip(index, strides).reduce(0) { $0 + $1.0 * $1.1 }
      out[i] = src[offset]
      for axis in stride(from: shape.count - 1, through: 0, by: -1) {
        index[axis] += 1
        if index[axis] < shape[axis] { break }
        index[axis] = 0
      }
    }
    return (shape, out.withUnsafeBytes { Data($0) })
  }

  // MARK: - 图像工具

  private static func pixelBuffer(from data: Data) -> CVPixelBuffer? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let w = cg.width, h = cg.height
    var buffer: CVPixelBuffer?
    let attrs: [CFString: Any] = [
      kCVPixelBufferCGImageCompatibilityKey: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey: true,
      kCVPixelBufferIOSurfacePropertiesKey: [:],
    ]
    let status = CVPixelBufferCreate(kCFAllocatorDefault, w, h,
                                     kCVPixelFormatType_32ARGB, attrs as CFDictionary, &buffer)
    guard status == kCVReturnSuccess, let b = buffer else { return nil }
    CVPixelBufferLockBaseAddress(b, [])
    defer { CVPixelBufferUnlockBaseAddress(b, []) }
    guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(b),
                              width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: CVPixelBufferGetBytesPerRow(b),
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else { return nil }
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
    return b
  }

  private static func png(from buffer: CVPixelBuffer) -> Data? {
    let ci = CIImage(cvPixelBuffer: buffer)
    let rep = NSCIImageRep(ciImage: ci)
    let image = NSImage(size: rep.size)
    image.addRepresentation(rep)
    guard let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let png = bitmap.representation(using: .png, properties: [:]) else { return nil }
    return png
  }

  /// 二维/四维 logits 数组转灰度 PNG。取最大值归一化到 0–255。
  private static func grayPNG(from array: MLMultiArray) -> Data? {
    guard array.shape.count >= 2 else { return nil }
    let h = array.shape[array.shape.count - 2].intValue
    let w = array.shape[array.shape.count - 1].intValue
    guard w > 0, h > 0 else { return nil }
    let ptr = array.dataPointer.assumingMemoryBound(to: Float.self)
    let vals = Array(UnsafeBufferPointer(start: ptr, count: array.count))
    let peak = vals.max() ?? 1
    guard peak > 0 else { return nil }
    var bytes = [UInt8](repeating: 0, count: w * h)
    for i in 0..<min(vals.count, w * h) {
      bytes[i] = UInt8(Swift.max(0, Swift.min(255, Int(vals[i] / peak * 255))))
    }
    guard let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                              bitmapInfo: CGImageAlphaInfo.none.rawValue),
          let cg = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: cg)
    return rep.representation(using: .png, properties: [:])
  }

  // MARK: - 目录与错误

  /// 本机验证的落点。与 SFTP 的 incoming 分开：那是相机推图，这是模型。
  static var userModelDir: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("CamImg/models", isDirectory: true)
  }

  static var bundleModelDir: URL {
    Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/AIModels", isDirectory: true)
  }

  private static func argError(_ names: String) -> FlutterError {
    FlutterError(code: "BAD_ARGS", message: "缺少参数：\(names)", details: nil)
  }
}
