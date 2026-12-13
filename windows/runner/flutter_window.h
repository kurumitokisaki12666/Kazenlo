#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <shellapi.h>

#include <memory>

#include "win32_window.h"

constexpr UINT kTrayIconMessage = WM_APP + 1;
constexpr UINT kWakeupInstanceMessage = WM_APP + 2;

// A window that hosts the Flutter view plus native Win32 tray & single-instance wakeup.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project,
                         bool start_hidden = false);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void InstallTrayIcon(HWND hwnd);
  void RemoveTrayIcon();
  void RestoreFromTray(HWND hwnd);
  void ShowTrayMenu(HWND hwnd);

  // The project to run.
  flutter::DartProject project_;
  bool start_hidden_ = false;
  bool tray_installed_ = false;
  bool exiting_ = false;
  NOTIFYICONDATAW tray_data_{};

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
