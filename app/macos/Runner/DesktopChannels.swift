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

  /// 诊断日志：桌面通道以前「静默失败」，出问题时无法区分是没注册、
  /// Dart 没调、还是 NSOpenPanel 被系统拒绝。统一写到固定文件，便于复现。
  /// 沙箱下 /tmp 会被重定位到容器，直接用容器内的 Application Support。
  private static let logURL: URL = {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    return base.appendingPathComponent("camimg-desktop-channels.log")
  }()
  static func log(_ message: String) {
    let line = "\(Date().timeIntervalSince1970) \(message)\n"
    NSLog("[CamImg] %@", message)
    if let h = FileHandle(forWritingAtPath: logURL.path) {
      h.seekToEndOfFile(); h.write(Data(line.utf8)); h.closeFile()
    } else {
      try? line.write(to: logURL, atomically: true, encoding: .utf8)
    }
  }

  static func register(controller: FlutterViewController) {
    log("REGISTER messenger=\(controller.engine.binaryMessenger)")
    let messenger = controller.engine.binaryMessenger
    let files = FlutterMethodChannel(name: Self.files, binaryMessenger: messenger)
    let gallery = FlutterMethodChannel(name: Self.gallery, binaryMessenger: messenger)
    let sftp = FlutterMethodChannel(name: Self.sftp, binaryMessenger: messenger)
    let perception = FlutterMethodChannel(name: Self.perception, binaryMessenger: messenger)

    files.setMethodCallHandler { call, result in
      log("FILES call=\(call.method)")
      switch call.method {
      // NSOpenPanel.runModal() 会阻塞调用线程。MethodChannel handler 在 Flutter
      // 平台线程上跑，一阻塞 UI 就冻结（点击无响应、窗口尺寸乱跳）。改成异步
      // begin()，回调里再 result。
      case "importPhotos": importPhotosAsync(call.arguments, result: result)
      case "pickFile": pickFileAsync(result)
      case "saveFile": saveFileAsync(call.arguments, result: result)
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

  private static func importPhotosAsync(_ arguments: Any?, result: @escaping FlutterResult) {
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
    panel.begin { response in
      log("IMPORT panel response=\(response.rawValue) urls=\(panel.urls.count) dir=\(dir)")
      guard response == .OK else { result([:]); return }

      var imported: [[String: Any]] = []
      var skipped: [String] = []
      for url in panel.urls {
        // 沙箱下 NSOpenPanel 返回的是 security-scoped URL：不先取得访问权限，
        // copyItem 会报「文件不存在」（用户明明在面板里选到了它）。
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = Self.uniqueName(url.lastPathComponent, in: target)
        do {
          try FileManager.default.copyItem(at: url, to: target.appendingPathComponent(name))
          imported.append(["name": name])
        } catch {
          log("IMPORT copy failed \(url.lastPathComponent): \(error.localizedDescription)")
          skipped.append("\(url.lastPathComponent): \(error.localizedDescription)")
        }
      }
      result(["imported": imported, "skipped": skipped, "heifBlocked": 0])
    }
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

  private static func pickFileAsync(_ result: @escaping FlutterResult) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowedContentTypes = ["camimg", "json", "xmp", "cube"].compactMap {
      UTType(filenameExtension: $0)
    }
    panel.message = "选择预设或配置文件"
    panel.begin { response in
      guard response == .OK, let url = panel.url else { result(nil); return }
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      guard let data = try? Data(contentsOf: url) else { result(nil); return }
      result([
        "name": url.lastPathComponent,
        "bytes": FlutterStandardTypedData(bytes: data),
      ])
    }
  }

  private static func saveFileAsync(_ arguments: Any?, result: @escaping FlutterResult) {
    let args = arguments as? [String: Any] ?? [:]
    let name = args["name"] as? String ?? "camimg"
    guard let data = args["bytes"] as? FlutterStandardTypedData else { result(false); return }
    let panel = NSSavePanel()
    panel.nameFieldStringValue = name
    panel.begin { response in
      guard response == .OK, let url = panel.url else { result(false); return }
      do {
        try data.data.write(to: url)
        result(true)
      } catch {
        result(FlutterError(code: "SAVE_FAILED", message: error.localizedDescription, details: nil))
      }
    }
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
