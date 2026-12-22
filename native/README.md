# Нативные библиотеки Hopper

Android и Windows используют [hev-socks5-tunnel, ревизия 80e1e93](https://github.com/heiher/hev-socks5-tunnel/tree/80e1e93dce825d94917942d7d1988a0a41982dcf). В приложении нет отдельного процесса sing-box. Flutter собирает интерфейс и прокси-мост. Нативный код преобразует пакеты виртуального адаптера в запросы SOCKS5.

| Файл | Назначение |
| --- | --- |
| `android/app/src/main/jniLibs/<ABI>/libhev-socks5-tunnel.so` | JNI для `arm64-v8a`, `armeabi-v7a` и `x86_64` |
| `windows/native/hev-socks5-tunnel.dll` | Движок для Windows x64 |
| `windows/native/wintun.dll` | Подписанная библиотека из [Wintun 0.14.1](https://www.wintun.net/builds/wintun-0.14.1.zip), вариант amd64 |

## Повторная сборка

Для запуска `tool/Build-Native.ps1` нужны Git for Windows, curl и Android NDK 28.2.13676358. Для Windows понадобятся также Visual Studio 2022 с инструментами C++ x64, Windows SDK и `vswhere`. Запускайте команды из корня проекта. Для первой загрузки исходников нужен интернет.

```powershell
.\tool\Build-Native.ps1 -StageOnly
.\tool\Build-Native.ps1 -Platform Android
.\tool\Build-Native.ps1 -Platform Windows
```

Вариант `-StageOnly` оставляет результаты в `build/native` для сверки, сохраняя рабочие файлы приложения. Без него скрипт также обновляет выбранные библиотеки в проекте. Для нестандартного пути к NDK укажите `-Ndk`. Полный идентификатор коммита, контрольные суммы загружаемых файлов и проверка подмодулей находятся в [скрипте](../tool/Build-Native.ps1).

Windows-версия компилируется Clang из NDK с заголовком `stdatomic.h` из LLVM 19.1.7 и компонуется через MSVC. Время компоновки может менять хеш локально собранной DLL. Оригинальный файл `wintun.dll` копируется без модификаций. Его SHA-256 равен `e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce`.

[Лицензии зависимостей](licenses/) включаются в ресурсы обеих сборок. В Windows доступна также папка `data/licenses`. Условия лицензии шрифта Nunito находятся в [OFL.txt](../assets/google_fonts/OFL.txt).
