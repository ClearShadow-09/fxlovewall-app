#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  // 1440x900：比默认的 1280x720 更高一点。侧栏 216 + 内容区，纵向留出
  // 一屏能看三条帖子，才不会一打开就需要滚动 —— 桌面窗口一开就带滚动条
  // 会给人「这软件很挤」的第一印象。
  Win32Window::Size size(1440, 900);
  // 窗口标题用 \\u 转义而不是直接写中文：这个 .cpp 是无 BOM 的 UTF-8，
  // 而 MSVC 默认按系统代码页（本机 GBK）读源文件，直接写中文会变成乱码。
  // 「复兴表白墙」= U+590D U+5174 U+8868 U+767D U+5899
  if (!window.Create(L"\u590D\u5174\u8868\u767D\u5899", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
