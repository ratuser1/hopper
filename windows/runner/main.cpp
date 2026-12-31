#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

extern "C" void HopperStop();
extern "C" int HopperIsAdmin();

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Только одна копия: вторая просто показывает окно первой.
  // (Две копии поверх одного системного прокси путали бы друг друга.)
  auto arguments = GetCommandLineArguments();
  HANDLE single = ::CreateMutexW(nullptr, TRUE, L"Local\\HopperSingleInstance");
  bool existing_instance = single && ::GetLastError() == ERROR_ALREADY_EXISTS;
  if (existing_instance && arguments.size() == 1 &&
      arguments.front() == "--elevated-restart" && HopperIsAdmin()) {
    // Let the first instance restore WinINET, flush its state and exit.
    const DWORD wait = WaitForSingleObject(single, 15000);
    existing_instance = wait != WAIT_OBJECT_0 && wait != WAIT_ABANDONED;
  }
  if (existing_instance) {
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Hopper");
    if (existing) {
      ::ShowWindow(existing, SW_RESTORE);
      ::SetForegroundWindow(existing);
    }
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(arguments));

  FlutterWindow window(project);
  // Размер как в десктопных макетах.
  Win32Window::Point origin(120, 60);
  Win32Window::Size size(1120, 720);
  if (!window.Create(L"Hopper", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  HopperStop();
  if (single) {
    ReleaseMutex(single);
    CloseHandle(single);
  }
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
