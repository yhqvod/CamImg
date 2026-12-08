import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers

/// macOS 上对应安卓 MainActivity 里的文件/相册/接收通道。
///
/// 只实现桌面能做到的部分：系统文件面板、落盘、在访达里定位。
/// 人像识别（MediaPipe）没有 macOS 实现，detect 返回 nil，调用方按
/// 「这张图没识别到人脸」处理——编辑页的人像锚点会继续走识别按钮提示。
enum DesktopChannels {
  static let files = "com.camimg.camimg/files"
  static let gallery = "com.camimg.camimg/gallery"
  static let sftp = "com.camimg.camimg/sftp"
  static let perception = "com.camimg.camimg/perception"

  static func register(controller: FlutterViewController) {
    let messenger = controller.engine.binaryMessenger
    let files = FlutterMethodChannel(name: Self.files, binaryMessenger: messenger)
    let gallery = FlutterMethodChannel(name: Self.gallery, binaryMessenger: messenger)
    let sftp = FlutterMethodChannel(name: Self.sftp, binaryMessenger: messenger)
    let perception = FlutterMethodChannel(name: Self.perception, binaryMessenger: messenger)

    files.setMethodCallHandler { call, result in
      switch call.method {
      case "importPhotos": result(importPhotos(call.arguments)); 
      case "pickFile": result(pickFile());
      case "saveFile": result(saveFile(call.arguments));
      case "shareFile": result(shareFile(call.arguments));
      case "shareCacheDir": result(Self.cacheDir.path);
      default: result(FlutterMethodNotImplemented)
      }
    }
    gallery.setMethodCallHandler { call, result in
      switch call.method {
      case "saveToGallery": result(saveToGallery(call.arguments));
      case "saveToCache": result(saveToCache(call.arguments));
      default: result(FlutterMethodNotImplemented)
      }
    }
    sftp.setMethodCallHandler { call, result in
      switch call.method {
      case "getIncomingDir": result(Self.incomingDir.path);
      case "isRunning": result(false);
      case "status": result([:]);
      default: result(FlutterMethodNotImplemented)
      }
    }
    perception.setMethodCallHandler { call, result in
      switch call.method {
      case "detect": result(nil);
      case "release": result(true);
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: - 目录

  private static var appRoot: URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Pictures/CamImg", isDirectory: true)
  }

  private static var incomingDir: URL {
    appRoot.appendingPathComponent("incoming", isDirectory: true)
  }

  private static var cacheDir: URL {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("CamImg/share", isDirectory: true)
  }

  private static func ensure(_ url: URL) {
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }

  private static let photoExtensions = [
    "jpg", "jpeg", "png", "heic", "tif", "tiff", "arw", "dng", "nef", "cr2", "raf", "rw2"
  ]

  // MARK: - 文件通道

  private static func importPhotos(_ arguments: Any?) -> [String: Any] {
    let args = arguments as? [String: Any] ?? [:]
    let dir = args["dir"] as? String ?? incomingDir.path
    let target = URL(fileURLWithPath: dir, isDirectory: true)
    ensure(target)

    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = true
    panel.allowedContentTypes = photoExtensions.compactMap { UTType(filenameExtension: $0) }
    panel.message = "选择要导入 CamImg 的照片"
    guard panel.runModal() == .OK else { return [:] }

    var imported: [[String: Any]] = []
    var skipped: [String] = []
    for url in panel.urls {
      let name = uniqueName(url.lastPathComponent, in: target)
      do {
        try FileManager.default.copyItem(at: url, to: target.appendingPathComponent(name))
        imported.append(["name": name])
      } catch {
        skipped.append("\(url.lastPathComponent): \(error.localizedDescription)")
      }
    }
    return ["imported": imported, "skipped": skipped, "heifBlocked": 0]
  }

  private static func uniqueName(_ name: String, in dir: URL) -> String {
    let stem = (name as NSString).deletingPathExtension
    let ext = (name as NSString).pathExtension
    var candidate = name
    var n = 1
    while FileManager.default.fileExists(atPath: dir.appendingPathComponent(candidate).path) {
      candidate = ext.isEmpty ? "\(stem)-\(n)" : "\(stem)-\(n).\(ext)"
      n += 1
    }
    return candidate
  }

  private static func pickFile() -> [String: Any]? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowedContentTypes = ["camimg", "json", "xmp", "cube"].compactMap {
      UTType(filenameExtension: $0)
    }
    panel.message = "选择预设或配置文件"
    guard panel.runModal() == .OK, let url = panel.url,
          let data = try? Data(contentsOf: url) else { return nil }
    return [
      "name": url.lastPathComponent,
      "bytes": FlutterStandardTypedData(bytes: data),
    ]
  }

  private static func saveFile(_ arguments: Any?) -> Bool {
    let args = arguments as? [String: Any] ?? [:]
    let name = args["name"] as? String ?? "camimg"
    guard let data = args["bytes"] as? FlutterStandardTypedData else { return false }
    let panel = NSSavePanel()
    panel.nameFieldStringValue = name
    guard panel.runModal() == .OK, let url = panel.url else { return false }
    try? data.data.write(to: url)
    return true
  }

  private static func shareFile(_ arguments: Any?) -> Bool {
    let args = arguments as? [String: Any] ?? [:]
    guard let path = args["path"] as? String else { return false }
    guard FileManager.default.fileExists(atPath: path) else { return false }
    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    return true
  }

  // MARK: - 相册通道

  private static func saveToGallery(_ arguments: Any?) -> Bool {
    guard let (data, name) = decodeImage(arguments) else { return false }
    let photos = appRoot.appendingPathComponent("photos", isDirectory: true)
    ensure(photos)
    try? data.write(to: photos.appendingPathComponent(name))
    return true
  }

  private static func saveToCache(_ arguments: Any?) -> String? {
    guard let (data, name) = decodeImage(arguments) else { return nil }
    ensure(cacheDir)
    let url = cacheDir.appendingPathComponent(name)
    try? data.write(to: url)
    return url.path
  }

  /// 安卓由原生层重压 JPEG 并把 EXIF/ICC 拼进去。桌面版拿到的是已经
  /// 编码好的字节，直接落盘；EXIF/ICC 参数在这里不重复插入，避免把
  /// 已经带元数据的 JPEG 写出两份 APP 段。
  private static func decodeImage(_ arguments: Any?) -> (Data, String)? {
    let args = arguments as? [String: Any] ?? [:]
    guard let typed = args["bytes"] as? FlutterStandardTypedData else { return nil }
    var name = args["fileName"] as? String ?? "camimg"
    let format = args["format"] as? String ?? "jpeg"
    let ext = (name as NSString).pathExtension.lowercased()
    if ext != format.lowercased() {
      name = (name as NSString).deletingPathExtension + "." + format
    }
    return (typed.data, name)
  }
}
