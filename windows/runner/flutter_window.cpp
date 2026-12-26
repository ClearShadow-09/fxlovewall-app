#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <windowsx.h>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"

namespace {

// 自绘标题栏的几何常量，单位是逻辑像素（96 dpi 下的 CSS 像素）。
// Dart 侧的 FxTitleBar 必须用同一组数值排版，否则拖动区域会和视觉错位。
//
// 44 是三处共同的结果：Windows 11 原生标题栏 32、微信电脑版 40、
// VS Code 自定义标题栏 35 —— 44 在 100% 缩放下按起来舒服，且足够放下
// 28px 高的按钮而上下还留 8px 呼吸。
constexpr int kTitleBarHeight = 44;

// 三个按钮各 46 宽（贴近 Windows 原生 caption 按钮的触感），
// 再留 4 的右内边距，合计 142。
constexpr int kCaptionButtonWidth = 46;
constexpr int kCaptionButtonsWidth = kCaptionButtonWidth * 3 + 4;

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {
  // 必须在 Create() 之前设定：Create() 里据此选择 WS_POPUP 并跳过
  // 原生的非客户区计算。
  SetFrameless(true);
}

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

  // 窗口控制通道。Flutter 侧的标题栏按钮通过它操作真实窗口，
  // 而不是走 window_manager 之类需要额外依赖的方案。
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "com.fxlovewall.app/window",
          &flutter::StandardMethodCodec::GetInstance());

  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const HWND hwnd = GetHandle();
        const std::string& method = call.method_name();

        if (method == "minimize") {
          ShowWindow(hwnd, SW_MINIMIZE);
          result->Success();
        } else if (method == "toggleMaximize") {
          ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
          NotifyWindowState();
          result->Success();
        } else if (method == "close") {
          PostMessage(hwnd, WM_CLOSE, 0, 0);
          result->Success();
        } else if (method == "isMaximized") {
          result->Success(flutter::EncodableValue(IsZoomed(hwnd) != FALSE));
        } else if (method == "startDrag") {
          // 拖动：标题带在 Flutter 里是普通控件，鼠标事件由 Flutter 视图
          // 收走，父窗口的 WM_NCHITTEST 根本轮不到。所以走这条通道主动
          // 进入系统的非客户区拖动循环 —— 这样 Aero Snap（拖到屏幕边缘
          // 自动贴边/最大化）也一并拿到，是纯 Flutter 侧无法实现的行为。
          //
          // lParam 必须是**光标所在的屏幕坐标**：系统拿它当这次拖动的起点，
          // 传 0 会让窗口瞬间跳到屏幕左上角的相对位置再跟随鼠标。
          POINT cursor{};
          GetCursorPos(&cursor);
          ReleaseCapture();
          SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION,
                      MAKELPARAM(cursor.x, cursor.y));
          result->Success();
        } else if (method == "startResize") {
          // 缩放：同理，窗口四边都被 Flutter 视图铺满，系统拿不到边缘
          // 命中，只能由 Dart 侧用一圈细边触发。参数是 WMSZ_* 方向码
          // （WMSZ_LEFT=1 … WMSZ_BOTTOMRIGHT=8），这里转成 SC_SIZE | 方向。
          int direction = 0;
          const auto* args = std::get_if<int32_t>(call.arguments());
          if (args != nullptr) {
            direction = *args;
          }
          POINT cursor{};
          GetCursorPos(&cursor);
          ReleaseCapture();
          SendMessage(hwnd, WM_SYSCOMMAND, SC_SIZE | direction,
                      MAKELPARAM(cursor.x, cursor.y));
          result->Success();
        } else if (method == "getBounds") {
          // 返回窗口的物理像素矩形，供 Dart 侧做边缘拖拽缩放时算增量。
          RECT rect{};
          GetWindowRect(hwnd, &rect);
          flutter::EncodableList list{
              flutter::EncodableValue(static_cast<int32_t>(rect.left)),
              flutter::EncodableValue(static_cast<int32_t>(rect.top)),
              flutter::EncodableValue(
                  static_cast<int32_t>(rect.right - rect.left)),
              flutter::EncodableValue(
                  static_cast<int32_t>(rect.bottom - rect.top)),
          };
          result->Success(flutter::EncodableValue(list));
        } else if (method == "setBounds") {
          // 由 Dart 侧在拖拽过程中逐帧算好新矩形再推过来，而不是让系统
          // 跑一遍 SC_SIZE 模态循环。
          //
          // 为什么不用 SC_SIZE：那条路要走 Windows 自己的模态消息循环，
          // 鼠标必须由系统真实捕获 —— 在自动化/合成输入（以及某些远程桌面
          // 场景）下它拿不到鼠标状态，会立刻结束、窗口纹丝不动。逐帧推
          // 矩形是纯计算，行为完全确定，也不依赖系统捕获。
          const auto* map = std::get_if<flutter::EncodableMap>(call.arguments());
          if (map == nullptr) {
            result->Error("bad_args", "setBounds expects a map");
            return;
          }
          auto read = [&map](const char* key) -> int32_t {
            auto it = map->find(flutter::EncodableValue(std::string(key)));
            if (it == map->end()) return 0;
            const auto* v = std::get_if<int32_t>(&it->second);
            return v != nullptr ? *v : 0;
          };
          const int32_t left = read("left");
          const int32_t top = read("top");
          const int32_t width = read("width");
          const int32_t height = read("height");
          SetWindowPos(hwnd, nullptr, left, top, width, height,
                       SWP_NOZORDER | SWP_NOACTIVATE);
          result->Success();
        } else {
          result->NotImplemented();
        }
      });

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
  if (window_channel_) {
    window_channel_->SetMethodCallHandler(nullptr);
    window_channel_ = nullptr;
  }

  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

int FlutterWindow::TitleBarHeight() const {
  return kTitleBarHeight;
}

int FlutterWindow::TitleBarButtonsWidth() const {
  return kCaptionButtonsWidth;
}

void FlutterWindow::NotifyWindowState() {
  if (!window_channel_) {
    return;
  }
  const HWND hwnd = GetHandle();
  window_channel_->InvokeMethod(
      "windowStateChanged",
      std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
          {flutter::EncodableValue("maximized"),
           flutter::EncodableValue(IsZoomed(hwnd) != FALSE)},
      }));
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

    // 最大化 / 还原状态变化时通知 Dart，让右上角图标在「放大」和
    // 「还原」之间切换。三条消息都要接：双击标题栏走的是
    // WM_NCLBUTTONDBLCLK → WM_SIZE，拖到屏幕边缘贴边走 WM_SIZE，
    // 而 Win+↑ / 系统菜单走 WM_SYSCOMMAND；只监听 WM_SIZE 会漏掉后两者。
    case WM_SIZE:
    case WM_SYSCOMMAND: {
      const LRESULT handled =
          Win32Window::MessageHandler(hwnd, message, wparam, lparam);
      // WM_SIZE 的 wparam 是 SIZE_MAXIMIZED / SIZE_RESTORED，只在两侧
      // 之间切换时才有意义；这里不做细分，交给 Dart 侧读 isMaximized，
      // 避免 C++ 维护一份会漂移的状态副本。
      if (message == WM_SIZE) {
        const UINT size_type = static_cast<UINT>(wparam);
        if (size_type == SIZE_MAXIMIZED || size_type == SIZE_RESTORED) {
          NotifyWindowState();
        }
      }
      return handled;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
