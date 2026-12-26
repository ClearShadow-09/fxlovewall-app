#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
//
// 这个窗口是无边框的：原生标题栏被 WM_NCCALCSIZE 裁掉，标题栏和右上角的
// 最小化 / 最大化 / 关闭三个按钮全部由 Flutter 画（见 lib/ui/widgets/
// fx_window_buttons.dart）。C++ 这边只负责两件事：
//
//   1. 告诉系统标题栏在哪一块是「可拖动区域」（WM_NCHITTEST → HTCAPTION）、
//      哪一块要交给 Flutter 收点击（右上角按钮区 → HTCLIENT）；
//   2. 通过 com.fxlovewall.app/window 通道把按钮点击落到真正的窗口操作上，
//      并把最大化状态变化推回 Dart，让按钮图标能跟着切换。
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

  // Win32Window: geometry of the self-drawn title bar, in logical pixels.
  int TitleBarHeight() const override;
  int TitleBarButtonsWidth() const override;

 private:
  // 把当前最大化状态推给 Dart（Dart 侧据此切换「放大 / 还原」图标）。
  void NotifyWindowState();

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // com.fxlovewall.app/window —— 窗口控制通道。
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
