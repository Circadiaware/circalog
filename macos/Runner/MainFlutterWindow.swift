import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var files: FlutterMethodChannel?
  private var haptics: FlutterMethodChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    haptics = FlutterMethodChannel(name: "org.circalog/haptics", binaryMessenger: flutterViewController.engine.binaryMessenger)
    haptics?.setMethodCallHandler { call, result in
      switch call.method {
      case "capability":
        result(true)
      case "confirmSave":
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    files = FlutterMethodChannel(name: "org.circalog/exchange", binaryMessenger: flutterViewController.engine.binaryMessenger)
    files?.setMethodCallHandler { call, result in
      guard call.method == "open" || call.method == "save" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let picker = NSOpenPanel()
      let folder = call.method == "save"
      picker.canChooseFiles = !folder
      picker.canChooseDirectories = folder
      picker.allowsMultipleSelection = false
      picker.canCreateDirectories = folder
      picker.message = folder ? "Choose a folder for the new file" : "Open a local diary file"
      picker.begin { response in
        result(response == .OK ? picker.url?.path : nil)
      }
    }

    super.awakeFromNib()
  }
}
