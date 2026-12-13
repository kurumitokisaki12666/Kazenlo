#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {
constexpr UINT kTrayIconId = 1001;
constexpr UINT kMenuShowId = 4001;
constexpr UINT kMenuExitId = 4002;
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool start_hidden)
    : project_(project), start_hidden_(start_hidden) {}

FlutterWindow::~FlutterWindow() {
  RemoveTrayIcon();
}

void FlutterWindow::InstallTrayIcon(HWND hwnd) {
  if (tray_installed_) return;
  tray_data_ = {};
  tray_data_.cbSize = sizeof(NOTIFYICONDATAW);
  tray_data_.hWnd = hwnd;
  tray_data_.uID = kTrayIconId;
  tray_data_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  tray_data_.uCallbackMessage = kTrayIconMessage;
  tray_data_.hIcon =
      LoadIcon(GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON));
  wcsncpy_s(tray_data_.szTip,
            L"Kazenlo - AvenRoute \u4ee3\u7406\u5ba2\u6237\u7aef", _TRUNCATE);
  if (Shell_NotifyIconW(NIM_ADD, &tray_data_)) {
    tray_installed_ = true;
  }
}

void FlutterWindow::RemoveTrayIcon() {
  if (!tray_installed_) return;
  Shell_NotifyIconW(NIM_DELETE, &tray_data_);
  tray_installed_ = false;
}

void FlutterWindow::RestoreFromTray(HWND hwnd) {
  ShowWindow(hwnd, SW_SHOW);
  if (IsIconic(hwnd)) {
    ShowWindow(hwnd, SW_RESTORE);
  }
  SetForegroundWindow(hwnd);
}

void FlutterWindow::ShowTrayMenu(HWND hwnd) {
  HMENU menu = CreatePopupMenu();
  if (!menu) return;
  AppendMenuW(menu, MF_STRING, kMenuShowId, L"\u663e\u793a\u4e3b\u7a97\u53e3");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kMenuExitId, L"\u9000\u51fa Kazenlo");

  POINT pt{};
  GetCursorPos(&pt);
  SetForegroundWindow(hwnd);
  UINT cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, pt.x, pt.y,
                            0, hwnd, nullptr);
  DestroyMenu(menu);

  if (cmd == kMenuShowId) {
    RestoreFromTray(hwnd);
  } else if (cmd == kMenuExitId) {
    exiting_ = true;
    RemoveTrayIcon();
    DestroyWindow(hwnd);
  }
}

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
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  InstallTrayIcon(GetHandle());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    if (!start_hidden_) {
      this->Show();
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  RemoveTrayIcon();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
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
    case kTrayIconMessage:
      if (lparam == WM_LBUTTONUP || lparam == WM_LBUTTONDBLCLK) {
        RestoreFromTray(hwnd);
        return 0;
      }
      if (lparam == WM_RBUTTONUP) {
        ShowTrayMenu(hwnd);
        return 0;
      }
      break;
    case kWakeupInstanceMessage:
      RestoreFromTray(hwnd);
      return 0;
    case WM_CLOSE:
      if (!exiting_ && tray_installed_) {
        ShowWindow(hwnd, SW_HIDE);
        ::SetProcessWorkingSetSize(::GetCurrentProcess(),
                                   static_cast<SIZE_T>(-1),
                                   static_cast<SIZE_T>(-1));
        return 0;
      }
      break;
    case WM_QUERYENDSESSION:
    case WM_ENDSESSION:
      exiting_ = true;
      RemoveTrayIcon();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
