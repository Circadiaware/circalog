import Flutter
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, UIDocumentPickerDelegate {
  private var files: FlutterMethodChannel?
  private var haptics: FlutterMethodChannel?
  private var pending: FlutterResult?
  private var output: (String, Data)?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let hapticsRegistrar = engineBridge.pluginRegistry.registrar(forPlugin: "CircalogHaptics") {
      haptics = FlutterMethodChannel(name: "org.circalog/haptics", binaryMessenger: hapticsRegistrar.messenger())
      haptics?.setMethodCallHandler { call, result in
        switch call.method {
        case "capability":
          result(true)
        case "confirmSave":
          let generator = UIImpactFeedbackGenerator(style: .medium)
          generator.prepare()
          generator.impactOccurred()
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CircalogExchange") else { return }
    files = FlutterMethodChannel(name: "org.circalog/exchange", binaryMessenger: registrar.messenger())
    files?.setMethodCallHandler { [weak self] call, reply in
      guard let self, self.pending == nil,
            let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
              .first(where: { $0.activationState == .foregroundActive }),
            let view = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
        reply(FlutterError(code: "busy", message: "No active document window.", details: nil))
        return
      }
      let save = call.method == "save"
      if save, let args = call.arguments as? [String: Any], let name = args["name"] as? String,
         let bytes = args["bytes"] as? FlutterStandardTypedData {
        self.output = (name, bytes.data)
      } else if call.method != "open" {
        reply(FlutterMethodNotImplemented)
        return
      }
      self.pending = reply
      let picker = UIDocumentPickerViewController(forOpeningContentTypes: save ? [.folder] : [.data], asCopy: false)
      picker.delegate = self
      view.present(picker, animated: true)
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    pending?(nil)
    pending = nil
    output = nil
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    defer { pending = nil; output = nil }
    guard let url = urls.first, url.startAccessingSecurityScopedResource() else {
      pending?(FlutterError(code: "file", message: "Access unavailable.", details: nil))
      return
    }
    defer { url.stopAccessingSecurityScopedResource() }
    do {
      var selected = url
      if let (name, bytes) = output {
        selected = url.appendingPathComponent(name)
        let stage = url.appendingPathComponent(name + ".part")
        try bytes.write(to: stage, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: stage) }
        guard try Data(contentsOf: stage) == bytes else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.moveItem(at: stage, to: selected)
      }
      let size = try selected.resourceValues(forKeys: [.fileSizeKey]).fileSize
      guard let size, size <= 32 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
      let data = try Data(contentsOf: selected)
      guard data.count == size else { throw CocoaError(.fileReadCorruptFile) }
      pending?(FlutterStandardTypedData(bytes: data))
    } catch {
      pending?(FlutterError(code: "file", message: "Choose an accessible local document.", details: nil))
    }
  }
}
