import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    // 安卓 MainActivity 里那套文件/相册/接收通道的桌面实现。
    DesktopChannels.register(controller: flutterViewController)

    // 三栏布局的实测尺寸（refs/spektra-macos-ui.md）。默认 storyboard 的
    // 689×606 装不下 370+1+498 的两条边栏，会直接溢出成黄黑条。
    let initial = NSSize(width: 1496, height: 1050)
    self.setContentSize(initial)
    self.minSize = NSSize(width: 1100, height: 720)
    self.center()

    let windowFrame = self.frame
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
