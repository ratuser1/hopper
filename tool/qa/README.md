# Локальные проверки Hopper

## Windows x64

Выполните из корня проекта. Нужны [инструменты для сборки нативных библиотек](../../native/README.md). Команда с `-StageOnly` собирает объекты для теста и сохраняет исходные DLL приложения.

```powershell
flutter pub get
.\tool\Build-Native.ps1 -Platform Windows -StageOnly
.\tool\qa\Test-WindowsTun.ps1
```

Скрипт собирает тестовую DLL в `build/qa/windows-tun`. В неё входят объектные файлы hev, код определения владельца соединения из `windows/runner/tun.cpp` и адаптер в памяти вместо Wintun. Сетевые адаптеры, маршруты и системный прокси на компьютере при этом не меняются.

Тесты пропускают пакеты TCP и UDP через hev и мост Hopper до локального сервера и проверяют содержимое ответа. В режиме всех приложений проверяется восстановление имени `hopper.test` в запросе SOCKS5 после ответа DNS. В режиме выбора программ проверяются решения для «Только эти» и «Кроме этих». Для проверки определения процессов создаются локальные соединения IPv4 и IPv6 с дочерним процессом PowerShell. Прямой маршрут UDP для IPv6 проверяется отдельно в `test/tun_test.dart`, поскольку адрес `::1` занимает шлюз lwIP.

Отдельно на тестовом компьютере с правами администратора проверьте запуск Wintun, установку двух маршрутов `/1` для каждого семейства адресов и их удаление при отключении. При переключении между режимами проверьте, что соединения выбранных и исключённых программ доходят по ожидаемым маршрутам.

## Android

Используйте отдельный эмулятор. На эмуляторах `ranchu` и `goldfish` тестовая служба VPN временно заменяет активный VPN, включает в туннель только Hopper и не читает пакеты. Вспомогательные APK собираются отдельно от клиента. Python слушает случайные порты на `127.0.0.1`, отвечает только на заданные тестовые запросы и не открывает соединений к запрошенным адресам.

На реальном устройстве `Hopper QA VPN` направляет в тестовый туннель только собственное приложение без разрешения на интернет. Служба останавливается через 20 секунд. Ранее работавший VPN нужно включить заново. В этот промежуток обычные приложения могут выходить в сеть напрямую. Команда копирования примера на телефоне отключена.

### Подготовка

Нужны Python 3.10+, Windows PowerShell, Android SDK и Build Tools 36.0.0, JDK и отладочный ключ Android. Сначала соберите Hopper по [основной инструкции](../../README.md). В отдельном окне из корня проекта запустите

```powershell
.\tool\qa\Build-AndroidQa.ps1
python -I -B tool\qa\fixture.py
```

Дождитесь строки `READY`. Во втором окне задайте серийный номер своего тестового эмулятора. Команды ниже проверяют тип устройства до установки.

```powershell
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
$serial = 'emulator-5582'
function Invoke-QaEmulator {
    if ($serial -notmatch '^emulator-\d+$' -or (& $adb -s $serial shell getprop ro.kernel.qemu) -ne '1') {
        throw 'Нужен эмулятор'
    }
    & $adb -s $serial @args
    if ($LASTEXITCODE) { throw 'Ошибка ADB' }
}

Invoke-QaEmulator install -r build\dist\Hopper-Android.apk
Invoke-QaEmulator install -r build\qa\client.apk
Invoke-QaEmulator install -r build\qa\handover.apk
$ports = Get-Content build\qa\ports.json -Raw | ConvertFrom-Json
foreach ($port in 37810,37811,37812,37813) {
    $target = $ports."$port"
    Invoke-QaEmulator reverse "tcp:$port" "tcp:$target"
}
```

После перезапуска Python повторите чтение `ports.json` и настройку `reverse`. Для UDP служба возвращает адрес хоста Android Emulator `10.0.2.2` и порт, выделенный при запуске.

### Профили и трафик

В Hopper выберите «Приложения» → «Только эти» → **Hopper QA** (`io.github.ratuser1.hopperqa`). Выберите один из тестовых профилей.

| Адрес | Тип | Доступ |
| --- | --- | --- |
| `127.0.0.1:37810` | SOCKS5 | Без пароля |
| `127.0.0.1:37811` | HTTP | Без пароля |
| `127.0.0.1:37812` | HTTP | `alice` / `example` |
| `127.0.0.1:37813` | SOCKS5 | `alice` / `example` |

Для цепочки у SOCKS5 на порту 37813 в поле «Подключаться через» выберите HTTP на порту 37812. Сохраните профиль. Включите Hopper и дайте разрешение на VPN. Запустите тестовый клиент.

```powershell
Invoke-QaEmulator shell am start -S -W -n io.github.ratuser1.hopperqa/.Check
```

При активном туннеле ожидаются `VPN = true` и ответы `OK` для `198.51.100.27`, `hopper.test` и `2001:db8::27`. Для одного сервера SOCKS5 в режиме «Напрямую» добавьте в конец команды `--ez udp true` и проверьте ещё два ответа UDP. После отключения ожидаются `VPN = false` и отсутствие сетевых запросов от клиента.

### Смена VPN

1. Отключите Hopper и запустите вторую службу. Подтвердите системный запрос в эмуляторе.
2. Откройте Hopper и нажмите подключение **один раз**.
3. Через 10 секунд проверьте журнал. После записи о тестовом VPN ожидается ровно одна новая строка `Established by io.github.ratuser1.hopper on`. Проверьте трафик через `.Check`. По очереди выключите и включите «Переподключение» и «Скорость в уведомлении». Новых записей об установке VPN быть не должно.
4. Снова запустите вторую службу. Hopper должен перейти в состояние «Отключено» и не пытаться забрать VPN обратно.

```powershell
Invoke-QaEmulator shell am start -W -n io.github.ratuser1.hopperqa.handover/.Peer
Invoke-QaEmulator shell am start -W -n io.github.ratuser1.hopper/.MainActivity
# Нажмите подключение, дождитесь стабильного состояния.
Invoke-QaEmulator shell logcat -d -s Vpn | Select-String 'Established by io.github.ratuser1.hopper'
```

Для проверки буфера обмена откройте редактор и выполните команду запуска `.Peer` с дополнительными аргументами `--ez copyExample true`. Вместо запуска VPN вспомогательное приложение положит в буфер тестовую ссылку. Нажмите «Вставить из буфера», проверьте подтверждение, закройте крестиком и убедитесь, что профиль не сохранился.

### Завершение

Отключите Hopper. Удалите только созданные пробросы и вспомогательные APK в выделенном эмуляторе. В окне с Python нажмите Ctrl+C.

```powershell
foreach ($port in 37810,37811,37812,37813) {
    Invoke-QaEmulator reverse --remove "tcp:$port"
}
Invoke-QaEmulator uninstall io.github.ratuser1.hopperqa.handover
Invoke-QaEmulator uninstall io.github.ratuser1.hopperqa
```
