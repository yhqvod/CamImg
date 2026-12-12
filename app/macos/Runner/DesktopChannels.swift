import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers
#if canImport(Darwin)
import Darwin
#endif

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

  /// 本机 AI 推理通道。强引用保活——它持有 MLModel 缓存，
  /// 不能像其它静态通道那样用完即弃。
  private static var inference: CoreMLInference?

  static func register(controller: FlutterViewController) {
    log("REGISTER messenger=\(controller.engine.binaryMessenger)")
    let messenger = controller.engine.binaryMessenger
    let files = FlutterMethodChannel(name: Self.files, binaryMessenger: messenger)
    let gallery = FlutterMethodChannel(name: Self.gallery, binaryMessenger: messenger)
    let sftp = FlutterMethodChannel(name: Self.sftp, binaryMessenger: messenger)
    let perception = FlutterMethodChannel(name: Self.perception, binaryMessenger: messenger)

    let ai = CoreMLInference(messenger: messenger)
    ai.register()
    inference = ai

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
      case "start":
        let args = call.arguments as? [String: Any] ?? [:]
        result(Self.startSftp(
          port: args["port"] as? Int ?? 2222,
          username: args["username"] as? String ?? "camimg",
          password: args["password"] as? String ?? "camimg"))
      case "stop": Self.stopSftp(); result(nil)
      case "isRunning": result(Self.sftpProcess?.isRunning ?? false)
      case "status": result(Self.sftpStatus())
      case "requestNotificationPermission": result(nil)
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

  // MARK: - 相机接收（SFTP 服务端）

  private static var sftpProcess: Process?
  private static var sftpPort: Int = 2222
  private static var sftpUser = "camimg"
  private static var sftpPass = "camimg"

  /// 本机内网 IP：与手机端一样展示给用户在相机上填。
  private static func primaryIP() -> String {
    var addresses = [String]()
    var ifaddr: UnsafeMutablePointer<ifaddrs>?
    if getifaddrs(&ifaddr) == 0, let first = ifaddr {
      var ptr: UnsafeMutablePointer<ifaddrs>? = first
      while let cur = ptr {
        let flags = Int32(cur.pointee.ifa_flags)
        let addr = cur.pointee.ifa_addr.pointee
        if flags & (IFF_UP | IFF_RUNNING) == (IFF_UP | IFF_RUNNING), addr.sa_family == sa_family_t(AF_INET) {
          var host = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
          var sin = addr
          inet_ntop(AF_INET, &sin, &host, socklen_t(INET_ADDRSTRLEN))
          let ip = String(cString: host)
          if ip != "127.0.0.1" { addresses.append(ip) }
        }
        ptr = cur.pointee.ifa_next
      }
      freeifaddrs(first)
    }
    return addresses.first ?? "127.0.0.1"
  }

  static func startSftp(port: Int, username: String, password: String) -> [String: Any] {
    stopSftp()
    guard let bin = Bundle.main.url(forResource: "camimg-sftp", withExtension: nil) else {
      return ["error": "SFTP 服务端组件缺失"]
    }
    ensure(incomingDir)
    // host key 必须放容器可写目录：Pictures 在沙箱下只许用户选中的文件，
    // 直接写会被拒（operation not permitted）。
    let hostKey = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("sftp_hostkey", isDirectory: false)
    let p = Process()
    p.executableURL = bin
    p.arguments = [
      "-port", "\(port)", "-root", incomingDir.path,
      "-user", username, "-pass", password, "-hostkey", hostKey.path,
    ]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do { try p.run() } catch {
      return ["error": "SFTP 启动失败：\(error.localizedDescription)"]
    }
    sftpProcess = p
    sftpPort = port
    sftpUser = username
    sftpPass = password
    // 给服务 200ms 绑定端口；失败则进程已退出。
    usleep(200_000)
    guard p.isRunning else {
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      let msg = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      log("SFTP EXIT stderr=\(msg)")
      return ["error": "SFTP 启动失败：\(msg.isEmpty ? "端口可能被占用" : msg)"]
    }
    log("SFTP started port=\(port) root=\(incomingDir.path)")
    return [
      "ip": primaryIP(), "port": port,
      "username": username, "password": password,
      "incomingDir": incomingDir.path, "running": true,
    ]
  }

  static func stopSftp() {
    guard let p = sftpProcess else { return }
    if p.isRunning { p.terminate() }
    sftpProcess = nil
    log("SFTP stopped")
  }

  static func sftpStatus() -> [String: Any] {
    guard let p = sftpProcess, p.isRunning else { return [:] }
    return [
      "ip": primaryIP(), "port": sftpPort,
      "username": sftpUser, "password": sftpPass,
      "incomingDir": incomingDir.path, "running": true,
    ]
  }

  // MARK: - 目录

  private static var appRoot: URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Pictures/CamImg", isDirectory: true)
  }

  /// 相机推图的落盘点。必须放容器可写区：沙箱子进程（camimg-sftp）
  /// 继承主 App 的 sandbox profile，写 Pictures/CamImg/incoming 会 permission denied。
  private static var incomingDir: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("CamImg/incoming", isDirectory: true)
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
        log("IMPORT url=\(url.path) scoped=\(scoped) exists=\(FileManager.default.fileExists(atPath: url.path)) readable=\(FileManager.default.isReadableFile(atPath: url.path))")
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = Self.uniqueName(url.lastPathComponent, in: target)
        do {
          try FileManager.default.copyItem(at: url, to: target.appendingPathComponent(name))
          imported.append(["name": name])
        } catch {
          let reason: String
          if !FileManager.default.fileExists(atPath: url.path) {
            reason = "文件不可读（可能是云端占位或已被移走）"
          } else if !FileManager.default.isReadableFile(atPath: url.path) {
            reason = "没有读取权限"
          } else {
            reason = error.localizedDescription
          }
          log("IMPORT copy failed \(url.path): \(reason)")
          skipped.append("\(url.lastPathComponent): \(reason)")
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
      // 沙箱下用户选中的 URL 带安全作用域，不 start 就写会 permission denied。
      let didStart = url.startAccessingSecurityScopedResource()
      defer { if didStart { url.stopAccessingSecurityScopedResource() } }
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
