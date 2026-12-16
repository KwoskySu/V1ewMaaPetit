#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <algorithm>
#include "host.h"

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

  auto argument = [&](const std::string& value) {
    return std::find(command_line_arguments.begin(), command_line_arguments.end(),value)!=command_line_arguments.end();
  };
  const bool check = argument("--self-test");
  const bool background = argument("--background");
  if (!check) {
    HANDLE guard = CreateMutexW(nullptr,FALSE,L"Local\\V1ewMaaPetitCommunityClient");
    if (guard && GetLastError()==ERROR_ALREADY_EXISTS) {
      HWND running = FindWindowW(nullptr,L"V1ewMaaPetit Community");
      if (running) {
        PostMessageW(running,WM_APP+5,0,0);
      } else {
        HWND old = FindWindowW(L"V1ewMaaPetitCommunityTray",nullptr);
        if (old) PostMessageW(old,WM_APP+5,0,0);
        if (!background) MessageBoxW(nullptr,L"旧版渔获助手正在运行。请从托盘退出旧版，再启动 V1ewMaaPetit。",L"V1ewMaaPetit Community",MB_OK | MB_ICONINFORMATION);
      }
      return EXIT_SUCCESS;
    }
  }
  Host::check=check;
  Host::background=background;
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(40, 35);
  Win32Window::Size size(1180, 760);
  if (!window.Create(L"V1ewMaaPetit Community", origin, size)) {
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
