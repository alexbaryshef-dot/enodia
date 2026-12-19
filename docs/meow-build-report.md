# meow-rs: отчёт о сборке (этап 2)

Дата: 2026-12-19. Ветка: `feat/meow-transport`.

## Что собрано

- Источник: `meow-rs/meow-rs`, тег `v0.32.0`, commit
  `1409ded27b5c4c61ef68e96b4387102c9fc995d8` (закреплён в workflow по SHA).
- Workflow: `.github/workflows/meow-build.yml`, финальный запуск
  [run 50505156121](https://github.com/alexbaryshef-dot/enodia/actions/runs/50505156121)
  (предыдущий run 50490927056 был без `mux` и не годится для UDP через Vision).
- Цель: `aarch64-unknown-linux-musl`.
- Возможности: `vless,vless-vision,vless-encryption,hysteria2,listener-socks5,mux`
  при `--no-default-features`. REALITY и XHTTP/WS/gRPC/H2/HTTPUpgrade идут в
  составе `vless`; TUN/TProxy-инбаунды и остальные протоколы в бинарь не
  включены. `mux` (Mux.Cool) обязателен: в meow 0.32 VLESS Vision несёт UDP
  только через Mux.Cool; без него Vision-узел объявляет `udp: false`, и
  UDP ASSOCIATE через hev работать не мог бы.
- Профиль: `opt-level=s`, `lto=true`, `codegen-units=1`, `strip=symbols`,
  `panic=abort` (переопределение release-профиля через `CARGO_*`; в самом
  meow-rs release по умолчанию `opt-level=z`).
- Сборка статическая; `cargo-zigbuild 0.23.2`, Zig 0.13.0.

## Результат

| Параметр | Значение |
|---|---:|
| Размер сырого ELF | 11 336 352 байт (10,81 МиБ) |
| Размер UPX 5.3.1 (`-9 --best --lzma`) | **3 583 096 байт** (3,42 МиБ) |
| SHA-256 сырого ELF | `7b58a02fda03394bf26e0a6a3527f64ed5686410dc55588733e44bb7899207bb` |
| SHA-256 UPX | `c4cc898ef55648d41c26fb129f5481b0b4c0e2f46ecd1ffcadec8105a1c6d691` |
| Формат | ELF 64-bit LSB executable, AArch64, statically linked, stripped |
| Динамический загрузчик | отсутствует (`INTERP` нет) |
| `DT_NEEDED` | отсутствуют |
| Проверка запуска | `qemu-aarch64 meow -v` → `Meow Meta 0.32.0` для сырого ELF и для UPX |

Артефакт Actions:
`meow-v0.32.0-aarch64-unknown-linux-musl-minimal` (сырой ELF, UPX-образ, их
`.sha256`, `BUILD-INFO.txt`, `UPX-INFO.txt`, версии QEMU). Скачать:
`gh run download 50505156121 --repo alexbaryshef-dot/enodia --name meow-v0.32.0-aarch64-unknown-linux-musl-minimal`.

## Сравнение с текущими бинарями Enodia (arm64, из bin-manifest.txt)

| Бинарь | Байт | МиБ |
|---|---:|---:|
| meow сырой (эта сборка) | 11 336 352 | 10,81 |
| meow UPX (кладётся в `bin/arm64/meow.user`) | 3 583 096 | 3,42 |
| xray 26.11.9 | 8 028 184 | 7,66 |
| hysteria v2.14.1 | 5 731 900 | 5,47 |
| xray + hysteria | 13 760 084 | 13,13 |

Выводы по размеру:

- Сырой ELF **больше Xray на 3 308 168 байт (≈3,15 МиБ)**. Поэтому в
  репозиторий/на роутер кладётся UPX-вариант: **3 583 096 байт**, это
  меньше Xray на 4 445 088 байт (≈4,24 МиБ) и меньше суммы Xray+Hysteria2
  на 10 176 988 байт (≈9,71 МиБ). UPX уже применяется в Enodia к другим
  бинарям; цена — распаковка при старте и возможный вклад в RSS (замер на
  живом RD15 остаётся этапом 3).
- UPX-образ проверен QEMU и `upx -t`; в рабочем виде установка использует
  именно его (`bin/arm64/meow.user`). Сырой ELF остаётся в артефакте для
  отладки/замеров.
- Это VLESS-only + Hysteria2 сборка без `full`-протоколов, дашборда,
  логирования в SQLite, TUN/TProxy. `mux` добавлен ради UDP; выкидывать
  его нельзя, если нужен UDP через Vision. Дальнейшее уменьшение возможно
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
