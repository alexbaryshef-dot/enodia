# meow-rs: отчёт о сборке (этап 2)

Дата: 2026-12-19. Ветка: `feat/meow-transport`.

## Что собрано

- Источник: `meow-rs/meow-rs`, тег `v0.32.0`, commit
  `1409ded27b5c4c61ef68e96b4387102c9fc995d8` (закреплён в workflow по SHA).
- Workflow: `.github/workflows/meow-build.yml`, ручной запуск
  [run 50490927056](https://github.com/alexbaryshef-dot/enodia/actions/runs/50490927056);
  сборка заняла около 7 минут.
- Цель: `aarch64-unknown-linux-musl`.
- Возможности: `vless,vless-vision,vless-encryption,hysteria2,listener-socks5`
  при `--no-default-features`. REALITY и XHTTP/WS/gRPC/H2/HTTPUpgrade идут в
  составе `vless`; TUN/TProxy-инбаунды и остальные протоколы в бинарь не
  включены.
- Профиль: `opt-level=s`, `lto=true`, `codegen-units=1`, `strip=symbols`,
  `panic=abort` (переопределение release-профиля через `CARGO_*`; в самом
  meow-rs release по умолчанию `opt-level=z`).
- Сборка статическая; `cargo-zigbuild 0.23.2`, Zig 0.13.0.

## Результат

| Параметр | Значение |
|---|---:|
| Размер ELF (устанавливаемый) | **11 061 280 байт** (10,55 МиБ) |
| gzip -9 (для передачи, не для установки) | 5 289 300 байт |
| SHA-256 | `0759249675c076d68a1af0e59494b3e0f94bb2e4682ff6b8e6f49b454fc8c92f` |
| Формат | ELF 64-bit LSB executable, AArch64, statically linked, stripped |
| Динамический загрузчик | отсутствует (`INTERP` нет) |
| `DT_NEEDED` | отсутствуют |
| Проверка запуска | `qemu-aarch64 meow -v` → `Meow Meta 0.32.0` |

Артефакт Actions:
`meow-v0.32.0-aarch64-unknown-linux-musl-minimal` (бинарник, `.sha256`,
`BUILD-INFO.txt`, `qemu-version.txt`). Ссылка на скачивание доступна через
`gh run download 50490927056 --repo alexbaryshef-dot/enodia --name meow-v0.32.0-aarch64-unknown-linux-musl-minimal`.

## Сравнение с текущими бинарями Enodia (arm64, из bin-manifest.txt)

| Бинарь | Байт | МиБ |
|---|---:|---:|
| meow (эта сборка) | 11 061 280 | 10,55 |
| xray 26.11.9 | 8 028 184 | 7,66 |
| hysteria v2.14.1 | 5 731 900 | 5,47 |
| xray + hysteria | 13 760 084 | 13,13 |

Выводы по размеру:

- **meow больше Xray на 3 033 096 байт (≈2,89 МиБ)** и не помещает Xray
  на флеш «бесплатно». Для пробного запуска нужно освободить место или
  держать бинарь вне `/data` (например, на накопителе/в `/tmp`).
- В перспективе meow вместо Xray **и** Hysteria2 меньше их суммы на
  2 698 804 байта (≈2,57 МиБ). Но это только после этапа 7.
- UPX не применялся. gzip-размер приведён только для передачи; в рабочем
  виде установлен сырой ELF.
- Это VLESS-only + Hysteria2 сборка без `full`-протоколов, дашборда,
  логирования в SQLite, TUN/TProxy. Дальнейшее уменьшение возможно
  отдельным билдом без `hysteria2`/`vless-encryption`, но текущий набор
  соответствует заказанному «VLESS + REALITY/XHTTP + Hysteria2».

## Что ещё не проверено

- Запуск на ядре 4.4 и на самом RD15; QEMU-проверка показала только, что
  бинарь исполняется под эмулятором AArch64.
- Валидация и работа конфигурации с VLESS-сервером, SOCKS5 TCP/UDP,
  hev/xtun, RSS и iperf3 — это этап 3, требует доступа к роутеру.
- Архитектура userspace на конкретном RD15: `gh-update.sh:bin_arch()` берёт
  ELF-класс `/bin/busybox`, а не `uname -m`. Нужно подтвердить на живом
  устройстве; при 32-битном BusyBox понадобится отдельная armv7-сборка.

