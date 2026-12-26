#include "win32_window.h"

#include <dwmapi.h>
#include <flutter_windows.h>
#include <windowsx.h>

#include "resource.h"

namespace {

/// Window attribute that enables dark mode window decorations.
///
/// Redefined in case the developer's machine has a Windows SDK older than
/// version 10.0.22000.0.
/// See: https://docs.microsoft.com/windows/win32/api/dwmapi/ne-dwmapi-dwmwindowattribute
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

/// Window corner rounding policy (Windows 11 22000+).
///
/// Redefined here so the file still compiles against an older Windows SDK,
/// exactly like the dark-mode attribute above.
/// See: https://learn.microsoft.com/windows/win32/api/dwmapi/ne-dwmapi-dwmwindowattribute
#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif

/// DWMWCP_ROUND: let DWM round the window corners with the system radius.
#ifndef DWMWCP_ROUND
#define DWMWCP_ROUND 2
#endif

constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

/// Registry key for app theme preference.
///
/// A value of 0 indicates apps should use dark mode. A non-zero or missing
/// value indicates apps should use light mode.
constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
  L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] = L"AppsUseLightTheme";

// The number of Win32Window objects that currently exist.
static int g_active_window_count = 0;

// Logical-pixel width of the invisible strip along each window edge that
// reports a resize hit. Only used by frameless windows, where Windows no
// longer draws (and therefore no longer hit-tests) a resize frame for us.
constexpr int kResizeBorderLogical = 5;

// Logical-pixel size of each corner grab area. Corners are square and larger
// than the edge strips so diagonal resizing stays comfortable.
constexpr int kResizeCornerLogical = 14;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

// Scale helper to convert logical scaler values to physical using passed in
// scale factor
int Scale(int source, double scale_factor) {
  return static_cast<int>(source * scale_factor);
}

// Dynamically loads the |EnableNonClientDpiScaling| from the User32 module.
// This API is only needed for PerMonitor V1 awareness mode.
void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  HMODULE user32_module = LoadLibraryA("User32.dll");
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
  }
  FreeLibrary(user32_module);
}

}  // namespace

// Manages the Win32Window's window class registration.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  // Returns the singleton registrar instance.
  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  // Returns the name of the window class, registering the class if it hasn't
  // previously been registered.
  const wchar_t* GetWindowClass();

  // Unregisters the window class. Should only be called if there are no
  // instances of the window.
  void UnregisterWindowClass();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;

  bool class_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass() {
  if (!class_registered_) {
    WNDCLASS window_class{};
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kWindowClassName;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.hIcon =
        LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
    window_class.hbrBackground = 0;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    RegisterClass(&window_class);
    class_registered_ = true;
  }
  return kWindowClassName;
}

void WindowClassRegistrar::UnregisterWindowClass() {
  UnregisterClass(kWindowClassName, nullptr);
  class_registered_ = false;
}

Win32Window::Win32Window() {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

bool Win32Window::Create(const std::wstring& title,
                         const Point& origin,
                         const Size& size) {
  Destroy();

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();

  const POINT target_point = {static_cast<LONG>(origin.x),
                              static_cast<LONG>(origin.y)};
  HMONITOR monitor = MonitorFromPoint(target_point, MONITOR_DEFAULTTONEAREST);
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  double scale_factor = dpi / 96.0;

  // 无边框模式下用 WS_POPUP 去掉原生标题栏，但保留 WS_THICKFRAME：
  //   - 有 WS_THICKFRAME，DWM 才会给窗口画投影，并保留系统级的拖动贴边
  //     （Aero Snap）、双击最大化、以及最大化时自动贴合工作区；
  //   - 边框本体由 WM_NCCALCSIZE 整体裁掉，客户区铺满整个窗口矩形，
  //     Flutter 画的内容就是「一直到边缘」的。
  // 没有 WS_THICKFRAME 的纯 WS_POPUP 会丢投影和贴边，窗口看起来是假的。
  const DWORD style = frameless_
                          ? (WS_POPUP | WS_THICKFRAME | WS_MAXIMIZEBOX |
                             WS_MINIMIZEBOX | WS_SYSMENU)
                          : WS_OVERLAPPEDWINDOW;

  HWND window = CreateWindow(
      window_class, title.c_str(), style,
      Scale(origin.x, scale_factor), Scale(origin.y, scale_factor),
      Scale(size.width, scale_factor), Scale(size.height, scale_factor),
      nullptr, nullptr, GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  if (frameless_) {
    // WS_POPUP 默认不进任务栏、不进 Alt+Tab。加 WS_EX_APPWINDOW 让它
    // 和普通应用一样出现在任务栏里，用户才能最小化/切换回来。
    LONG_PTR ex_style = GetWindowLongPtr(window, GWL_EXSTYLE);
    SetWindowLongPtr(window, GWL_EXSTYLE,
                     ex_style | WS_EX_APPWINDOW);

    // 让窗口一创建就是客户区尺寸 —— 否则 Create 传的宽高被当成窗口外框，
    // 裁掉边框后内容会比预期小一圈。
    RECT frame;
    GetWindowRect(window, &frame);
    SetWindowPos(window, nullptr, 0, 0, frame.right - frame.left,
                 frame.bottom - frame.top,
                 SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
  }

  UpdateTheme(window);

  if (frameless_) {
    // 自绘标题栏把原生边框整块裁掉之后，Windows 不再替我们给窗口加圆角 ——
    // DWM 的圆角是跟着「有系统边框」这件事走的。要恢复它，得显式告诉 DWM
    // 按系统半径切：DWMWCP_ROUND。Windows 11 才有这个属性，Win10 上
    // DwmSetWindowAttribute 会直接返回失败，静默忽略即可（Win10 的窗口
    // 本来就是直角，用户不会有落差）。
    const int pref = DWMWCP_ROUND;
    DwmSetWindowAttribute(window, DWMWA_WINDOW_CORNER_PREFERENCE, &pref,
                          sizeof(pref));
  }

  return OnCreate();
}

bool Win32Window::Show() {
  return ShowWindow(window_handle_, SW_SHOWNORMAL);
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT
Win32Window::MessageHandler(HWND hwnd,
                            UINT const message,
                            WPARAM const wparam,
                            LPARAM const lparam) noexcept {
  switch (message) {
    case WM_NCCALCSIZE: {
      // 无边框模式的核心：告诉 Windows「非客户区高度为 0」，客户区从窗口
      // 矩形的最顶边开始。窗口保留 WS_THICKFRAME（要有它才有投影和贴边），
      // 但这里把系统本该留下的边框宽度整段扣掉。
      //
      // wparam == TRUE 时 lparam 是 NCCALCSIZE_PARAMS，Windows 用它来询问
      // 客户区矩形；直接把 rgrc[0] 保持不动即「一点都不让给非客户区」。
      // 必须 return 0 而不是交给 DefWindowProc，否则系统会重新算一遍边框。
      if (frameless_) {
        if (wparam == TRUE) {
          auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
          if (IsZoomed(hwnd)) {
            // 最大化时 Windows 把窗口矩形撑到「工作区 + 四周外框厚度」，
            // 不扣回来的话四边的内容会被推到屏幕外，帖子的首尾字直接看不见。
            const int frame_x = GetSystemMetrics(SM_CXSIZEFRAME) +
                                GetSystemMetrics(SM_CXPADDEDBORDER);
            const int frame_y = GetSystemMetrics(SM_CYSIZEFRAME) +
                                GetSystemMetrics(SM_CXPADDEDBORDER);
            params->rgrc[0].left += frame_x;
            params->rgrc[0].right -= frame_x;
            params->rgrc[0].top += frame_y;
            params->rgrc[0].bottom -= frame_y;
          }
        }
        return 0;
      }
      break;
    }

    case WM_NCHITTEST: {
      // 无边框窗口没有系统标题栏，拖动和缩放都得自己算：
      //   - 四角/四边 → 对应的 HT* 缩放码，交给系统执行真实的 resize；
      //   - 顶部一条标题带 → HTCAPTION，系统就会给出拖动、双击最大化、
      //     拖到屏幕边缘贴边（Aero Snap）这一整套原生行为；
      //   - 标题带右端的按钮区 → HTCLIENT，让 Flutter 画的那三个按钮
      //     收到真实点击（返回 HTCAPTION 的话点击会被当作拖动）。
      if (frameless_) {
        RECT window_rect;
        GetWindowRect(hwnd, &window_rect);

        const UINT dpi =
            child_content_ != nullptr ? GetDpiForWindow(child_content_)
                                      : GetDpiForWindow(hwnd);
        const double scale = static_cast<double>(dpi) / 96.0;
        const int border = static_cast<int>(kResizeBorderLogical * scale);
        const int corner = static_cast<int>(kResizeCornerLogical * scale);
        const int caption_h = static_cast<int>(TitleBarHeight() * scale);
        const int buttons_w = static_cast<int>(TitleBarButtonsWidth() * scale);

        const int x = GET_X_LPARAM(lparam) - window_rect.left;
        const int y = GET_Y_LPARAM(lparam) - window_rect.top;
        const int w = window_rect.right - window_rect.left;
        const int h = window_rect.bottom - window_rect.top;

        // 最大化时不要报缩放码：否则用户能从最大化窗口的边缘把它拖变形，
        // 观感很怪，也和所有自绘标题栏的应用不一致。
        const bool maximized = IsZoomed(hwnd) != FALSE;

        if (!maximized) {
          const bool left = x < border;
          const bool right = x >= w - border;
          const bool top = y < border;
          const bool bottom = y >= h - border;

          const bool near_left = x < corner;
          const bool near_right = x >= w - corner;
          const bool near_top = y < corner;
          const bool near_bottom = y >= h - corner;

          if (near_top && near_left) return HTTOPLEFT;
          if (near_top && near_right) return HTTOPRIGHT;
          if (near_bottom && near_left) return HTBOTTOMLEFT;
          if (near_bottom && near_right) return HTBOTTOMRIGHT;
          if (top) return HTTOP;
          if (bottom) return HTBOTTOM;
          if (left) return HTLEFT;
          if (right) return HTRIGHT;
        }

        // 标题带：留出右侧按钮区，其余整条都可拖动。
        if (y < caption_h) {
          if (buttons_w > 0 && x >= w - buttons_w) {
            return HTCLIENT;
          }
          return HTCAPTION;
        }
      }
      break;
    }
    case WM_DESTROY:
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_DPICHANGED: {
      auto newRectSize = reinterpret_cast<RECT*>(lparam);
      LONG newWidth = newRectSize->right - newRectSize->left;
      LONG newHeight = newRectSize->bottom - newRectSize->top;

      SetWindowPos(hwnd, nullptr, newRectSize->left, newRectSize->top, newWidth,
                   newHeight, SWP_NOZORDER | SWP_NOACTIVATE);

      return 0;
    }
    case WM_SIZE: {
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        // Size and position the child window.
        MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, TRUE);
      }
      return 0;
    }

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        SetFocus(child_content_);
      }
      return 0;

    // 最小尺寸。窗口一窄，侧栏（展开 216 + 内容区）就挤成一团：
    // 顶栏工具栏会折行、卡片被压到只剩一两个字宽。
    // 640x520 是「还能用」的下限，再小就应该由用户自己去用手机端。
    case WM_GETMINMAXINFO: {
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      const UINT dpi = child_content_ != nullptr
                           ? GetDpiForWindow(child_content_)
                           : GetDpiForWindow(hwnd);
      const double scale = static_cast<double>(dpi) / 96.0;
      if (frameless_) {
        // 没有原生标题栏，就不该把 SM_CYCAPTION 算进最小高度，
        // 边框厚度也不再计入。
        info->ptMinTrackSize.x = static_cast<LONG>(640 * scale);
        info->ptMinTrackSize.y = static_cast<LONG>(520 * scale);
      } else {
        info->ptMinTrackSize.x =
            static_cast<LONG>(620 * scale) + (GetSystemMetrics(SM_CXSIZEFRAME) * 2);
        info->ptMinTrackSize.y =
            static_cast<LONG>(480 * scale) + (GetSystemMetrics(SM_CYSIZEFRAME) * 2) +
            GetSystemMetrics(SM_CYCAPTION);
      }
      return 0;
    }

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      UpdateTheme(hwnd);
      return 0;
  }

  return DefWindowProc(window_handle_, message, wparam, lparam);
}

void Win32Window::Destroy() {
  OnDestroy();

  if (window_handle_) {
    DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  SetParent(content, window_handle_);
  RECT frame = GetClientArea();

  MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
             frame.bottom - frame.top, true);

  SetFocus(child_content_);
}

RECT Win32Window::GetClientArea() {
  RECT frame;
  GetClientRect(window_handle_, &frame);
  return frame;
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

void Win32Window::SetFrameless(bool frameless) {
  frameless_ = frameless;
}

bool Win32Window::OnCreate() {
  // No-op; provided for subclasses.
  return true;
}

void Win32Window::OnDestroy() {
  // No-op; provided for subclasses.
}

void Win32Window::UpdateTheme(HWND const window) {
  DWORD light_mode;
  DWORD light_mode_size = sizeof(light_mode);
  LSTATUS result = RegGetValue(HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
                               kGetPreferredBrightnessRegValue,
                               RRF_RT_REG_DWORD, nullptr, &light_mode,
                               &light_mode_size);

  if (result == ERROR_SUCCESS) {
    BOOL enable_dark_mode = light_mode == 0;
    DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE,
                          &enable_dark_mode, sizeof(enable_dark_mode));
  }
}
