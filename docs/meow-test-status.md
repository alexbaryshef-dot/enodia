# meow-интеграция: статус проверок

> **Обновление 19–20.12:** роутер выдал `uname -m = armv7l`, CPU VFPv4,
> BusyBox ELF32 ARM. Собрана и проверена ARMv7 hard-float сборка
> (run 50508407411). На RD15 hev/xtun manual-тест прошёл для
> TCP+TLS+Vision: TCP и UDP через hev работают. Однако **активный gRPC
> REALITY-профиль падает внутри meow 0.32.0** (`grpc: write buffer changed
> after Pending`) — полная замена Xray для этого провайдера заблокирована.
> Подробности: `docs/rd15-live-test-report.md`.

Дата: 2026-12-19. Ветка: `feat/meow-transport`.

## Пройдено

### Сборка (этап 2)

- Run: [50506808679](https://github.com/alexbaryshef-dot/enodia/actions/runs/50506808679) — success.
- `meow-rs v0.32.0`, `aarch64-unknown-linux-musl`, features
  `vless,vless-vision,vless-encryption,hysteria2,listener-mixed,mux`.
- Сырой ELF: 11 706 656 байт, SHA-256
  `f6727915d04588a2167e5fdb9d6b68d704e232a2893c5e1abcf461f699b4af91`.
- UPX 5.3.1: 3 692 800 байт, SHA-256
  `0bac35aa7aa8805902433469dfc52ebdb74943339760c52577b0063859aa81e3`;
  именно он лежит в `bin/arm64/meow.user`.
- Оба образа прошли `qemu-aarch64 … -v` → `Meow Meta 0.32.0`,
  `upx -t`; ELF64 AArch64, статический, stripped, без `INTERP` и
  `DT_NEEDED`.

### Статические тесты

- Run [50506687974](https://github.com/alexbaryshef-dot/enodia/actions/runs/50506687974) — success:
  `sh -n` изменённых shell-файлов, `py_compile enodia.py`,
  конвертация `vless://` и base64-подписки в Clash YAML, проверки отсутствия
  tun/tproxy/redir/routing-mark в результате.
- `web/assets/panel.js` проверен `node --check` локально.
- `meow-convert.sh` и `transport-meow.sh` проверены ShellCheck (errors=0).

### Лабораторный тест UDP ASSOCIATE (без роутера)

- Run: [50507766471](https://github.com/alexbaryshef-dot/enodia/actions/runs/50507766471) — success.
- Окружение: GitHub Ubuntu x86_64; Xray-core 26.11.9 сервером с
  VLESS + TLS + XTLS Vision; минимальный aarch64-бинарь meow под
  `qemu-aarch64`; локальный HTTP-сервер и UDP-эхо на 127.0.0.1.
- Конвертер `meow-convert.sh xray` сделал YAML из Xray JSON; `meow -t`
  принял его.
- **TCP:** `curl --socks5-hostname 127.0.0.1:10808 http://127.0.0.1:18080/`
  → `SOCKS5 request granted`, `200 OK`, тело `meow-lab-tcp-ok`.
- **UDP:** клиент выполнил SOCKS5 `UDP ASSOCIATE`, получил relay
  `127.0.0.1:42569`, отправил UDP-датаграмму с SOCKS5-UDP-заголовком на
  `127.0.0.1:19999`; Xray-лог сервера показал
  `accepted udp:127.0.0.1:19999 [direct]`; вернулось 25 байт с
  `meow-lab-udp-ok`.
- В логе meow было предупреждение, что UDP через Vision идёт через
  Mux.Cool; оно ожидаемо и подтверждает необходимость `mux` в сборке.
  Без `mux` функция UDP на Vision-узле отключилась бы.

Это доказывает, что минимальная сборка meow умеет UDP ASSOCIATE и
проводит UDP через VLESS Vision+TLS до реального Xray-сервера. Это **не**
заменяет проверку hev/xtun на RD15: он использует тот же SOCKS5 UDP
ASSOCIATE, но добавляет TUN, kernel 5.4.213, iptables RD15 и watchdog, которые
лаборатория не воспроизводит.

## Что осталось после живого теста 19–20.12.2026

Manual-этап 3 на RD15 выполнен частично (см. `docs/rd15-live-test-report.md`):
ARMv7 `meow -v/-t`, TCP через SOCKS, hev/xtun и TCP+UDP через xtun на
профиле VLESS TCP+TLS+Vision прошли. Полный baseline Xray снят (19 232 kB
RSS, HWM 29 188 kB), meow на TCP-профиле — 11 416 / 14 708 kB; скорость
измерена `curl` (iperf3 на роутере нет).

Не выполнено / заблокировано:

- **gRPC+REALITY** (активный профиль Poland) падает в meow 0.32.0 с
  `grpc: write buffer changed after Pending`; без исправления meow
  полная замена Xray для этого провайдера невозможна;
- постоянная установка компонента: на `/data` свободно 2 796 kB, а UPX
  meow armv7 — 3 797 212 байт; нужно сначала освободить место/снять Xray;
- оставшиеся сценарии этапа 6: ребут, смена транспорта, failover, слоты,
  DNS, полный fail-open table 1000 и сутки памяти;
- этап 7 (Hysteria2) не начинался.

Исходное состояние роутера восстановлено: VPN оставлен выключенным, как при
входе; временные правила, тестовые процессы и файлы в `/tmp` удалены.
