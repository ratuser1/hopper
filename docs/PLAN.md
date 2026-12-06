# Hopper — план

## Сейчас готово (Android, этап 1 — интерфейс)

- Все 5 экранов по макетам из `htmls/`: Главная, Прокси, Новый/Изменить прокси, Приложения, Настройки.
- Тема из Claude Design (`lib/theme/hopper_theme.dart`), Nunito вшит в APK.
- Список прокси сохраняется на телефоне, ссылки `socks5://` / `http://` подхватываются из буфера.
- Реальная проверка прокси: время TCP-соединения с сервером («62 мс» / «нет ответа»).
- Реальный список установленных приложений (Kotlin, `MainActivity.kt`).
- Переключатель темы: Системная / Светлая / Тёмная (по умолчанию светлая; тёмная ещё не вычитана по макетам).

**Важно:** кнопка питания пока только проверяет, что сервер отвечает. Трафик телефона через прокси ещё не идёт — это этап 2.

## Этап 2 — Android: настоящий туннель

1. `HopperVpnService` (Android `VpnService`): поднимает TUN-интерфейс.
2. tun2socks — превращает пакеты TUN в соединения через SOCKS5/HTTP:
   - вариант А: [hev-socks5-tunnel](https://github.com/heiher/hev-socks5-tunnel) (C, очень лёгкий, только SOCKS5 — HTTP-прокси придётся обернуть);
   - вариант Б: [xjasonlyu/tun2socks](https://github.com/xjasonlyu/tun2socks) через gomobile (Go уже стоит; умеет и SOCKS5, и HTTP). **Рекомендую Б** из-за HTTP.
3. Режимы «Только эти / Кроме этих» → `VpnService.Builder.addAllowedApplication / addDisallowedApplication`.
4. DNS через прокси (иначе утечки), IPv6 — либо через туннель, либо заблокировать.
5. Уведомление (foreground service) со скоростью — настройка «Скорость в уведомлении».
6. «Автозапуск» → BOOT_COMPLETED + Always-on VPN; «Переподключение» → наблюдение за сетью.
7. Плитка в шторке (Quick Settings Tile) — включать одним касанием.
8. Нужен NDK 28 (через Android Studio → SDK Manager, т.к. `sdkmanager` не ходит через системный прокси с паролем).

## Этап 3 — Windows

- Интерфейс тот же (Flutter desktop), окно ~420×860, нижняя панель → можно оставить.
- Режим «Все приложения»: системный прокси (WinINET, `InternetSetOption`) — просто, но работает только для программ, уважающих системный прокси.
- Полноценный режим: [wintun](https://www.wintun.net/) + tun2socks (тот же Go-код, что и на Android) — нужен запуск от администратора.
- «По приложениям» на Windows: WFP-фильтры по пути exe — сложно, отложить.
- Иконка в трее, автозапуск через реестр `Run`.

## Этап 4 — macOS (дальний ящик)

- Flutter macOS + Network Extension (`NEPacketTunnelProvider`) — нужен платный Apple Developer аккаунт и подпись с entitlement `packet-tunnel-provider`.
- Без аккаунта: только системный прокси через `networksetup -setsocksfirewallproxy` (просто, но без выбора приложений).
- Внутри Packet Tunnel — тот же tun2socks (Go собирается под darwin).
- «По приложениям» на macOS — только через `NEAppProxyProvider`/per-app VPN (MDM) — фактически недоступно, не обещаем.
- Меню-бар вместо нижней панели, иконка в строке меню.
