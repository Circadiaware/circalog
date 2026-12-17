#include "flutter_window.h"

#include <optional>
#include <shobjidl.h>
#include <wrl/client.h>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

namespace {
using Value = flutter::EncodableValue;
using Reply = std::unique_ptr<flutter::MethodResult<Value>>;

// Pick an existing directory, never an existing file as a write target. Dart writes, closes and verifies a uniquely named new file in that directory.
void PickFile(HWND window, const flutter::MethodCall<Value>& call, Reply reply) {
  const bool folder = call.method_name() == "save";
  if (!folder && call.method_name() != "open") {
    reply->NotImplemented();
    return;
  }
  Microsoft::WRL::ComPtr<IFileOpenDialog> dialog;
  HRESULT hr = CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(dialog.GetAddressOf()));
  DWORD options = 0;
  if (SUCCEEDED(hr)) hr = dialog->GetOptions(&options);
  if (SUCCEEDED(hr)) {
    hr = dialog->SetOptions(options | FOS_DONTADDTORECENT | FOS_FORCEFILESYSTEM |
        FOS_PATHMUSTEXIST | (folder ? FOS_PICKFOLDERS : FOS_FILEMUSTEXIST));
  }
  if (SUCCEEDED(hr)) hr = dialog->SetTitle(folder ? L"Choose a folder for the new file" : L"Open a local diary file");
  if (SUCCEEDED(hr)) hr = dialog->Show(window);
  if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
    reply->Success();
    return;
  }
  Microsoft::WRL::ComPtr<IShellItem> item;
  if (SUCCEEDED(hr)) hr = dialog->GetResult(item.GetAddressOf());
  PWSTR name = nullptr;
  if (SUCCEEDED(hr)) hr = item->GetDisplayName(SIGDN_FILESYSPATH, &name);
  const auto path = Utf8FromUtf16(name);
  CoTaskMemFree(name);
  if (FAILED(hr) || path.empty()) {
    reply->Error("file", "Could not open the selected location.");
    return;
  }
  reply->Success(Value(path));
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  files_ = std::make_unique<flutter::MethodChannel<Value>>(
      flutter_controller_->engine()->messenger(), "org.circalog/exchange",
      &flutter::StandardMethodCodec::GetInstance());
  files_->SetMethodCallHandler([this](const auto& call, Reply reply) {
    PickFile(GetHandle(), call, std::move(reply));
  });
  light_ = std::make_unique<AmbientLight>(
      GetHandle(), flutter_controller_->engine()->messenger());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (files_) files_->SetMethodCallHandler(nullptr);
  files_.reset();
  light_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (light_ && message == AmbientLight::kReady) {
    light_->Complete(wparam);
    return 0;
  }
  if (light_ && message == WM_ACTIVATE && LOWORD(wparam) == WA_INACTIVE) {
    light_->CancelAll();
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
