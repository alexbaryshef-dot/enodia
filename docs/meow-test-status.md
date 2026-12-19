# meow-интеграция: статус проверок

> **Обновление 19–20.12:** роутер выдал `uname -m = armv7l`, CPU VFPv4,
> BusyBox ELF32 ARM. Собрана ARMv7 hard-float сборка (run 50508407411).
> Первый live-тест выявил баг gRPC в meow 0.32.0, но он исправлен локальным
> патчем `patches/meow-grpc-reslice.patch`; патченная сборка
> (run 50510017480) на RD15 **работает на активном gRPC+REALITY-профиле
> Poland**: TCP через SOCKS, TCP и UDP через hev/xtun. Подробности:
> `docs/meow-grpc-patch.md` и `docs/rd15-live-test-report.md`.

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

## Живой тест после патча gRPC

Патченная ARMv7-сборка (run 50510017480) проверена на RD15
(см. `docs/rd15-live-test-report.md`, `docs/meow-grpc-patch.md`):

- `meow -v/-t` активного профиля Poland (VLESS+gRPC+REALITY) — успешно;
- TCP через SOCKS: egress 144.31.2.24, 10 МБ Cloudflare за 2.408 с
  (4.15 МБ/с; у Xray на том же профиле в двух замерах 2.03 и 1.54 МБ/с);
- RSS meow 11 112 kB, HWM 14 708 kB, 3 потока против Xray
  23 320 / 28 448 kB, 11 потоков на втором замере;
- через hev/xtun на этом же активном gRPC+REALITY профиле прошли
  UDP DNS (`nslookup example.com 1.1.1.1`) и TCP (`curl` → 144.31.2.24);
- тестовые процессы/файлы удалены; VPN возвращён в **ON**, как был на
  момент второго входа на роутер (установленный Xray работает).

## Что осталось

- **постоянная установка выполнена 20.12:** с разрешения владельца удалён
  `xray.sqfs`, патченый meow 3 795 804 байт установлен в
  `/data/usr/app/enodia-bin/meow`, новые runtime-скрипты — в
  `/data/usr/app/enodia`; `engine=meow`, `/data` свободно 6 100 kB;
  **ребут пройден** — meow поднялся автоматически (PID 21243, xtun,
  table 1000, egress 144.31.2.24, ready/health = 0; RSS 15 556 kB,
  HWM 18 440 kB, hev RSS 824 kB);
- оставшиеся сценарии этапа 6: слоты, failover, смена транспорта между
  движками/носителями, полный fail-open после постоянной установки и
  сутки RSS; staged-интеграция 20.12 01:04 прошла успешно после
  исправления `APPLY_BYPASS` — TCP SOCKS и UDP DNS через xtun/table 1000,
  up/down rc=0; см. `docs/rd15-live-test-report.md`;
- этап 7 (Hysteria2) не начинался.
