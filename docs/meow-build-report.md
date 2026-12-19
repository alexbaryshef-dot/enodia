# meow-rs: отчёт о сборке (этап 2)

> **Корректировка по факту:** `uname -m` на RD15 — `armv7l`, BusyBox ELF32 ARM,
> CPU с VFPv4. Поэтому основной целевой бинарь — **`armv7-unknown-linux-musleabihf`**.
> Исходная сборка run 50508407411 прошла `meow -v/-t`, но живой тест вскрыл
> баг gRPC; он исправлен патчем `patches/meow-grpc-reslice.patch`.
> **Итоговые бинари** — из run [50510017480](https://github.com/alexbaryshef-dot/enodia/actions/runs/50510017480)
> (патченные, обе архитектуры):
> - armv7: сырой ELF 11 689 504 байт, UPX **3 795 804** байт,
>   SHA-256 UPX `5b3b8c2b77315427611b94f6b1999ebeb77aafb0dfa20e1af1b48fd1f5f3f081`;
> - aarch64: сырой ELF 11 706 848 байт, UPX **3 692 820** байт,
>   SHA-256 UPX `e6a74e4f08eccb30aa55c706f04e4723c8dffea028d553a9ee0a719f5d96237a`.
>
> Патченный armv7 прошёл `meow -v/-t` и живой тест RD15 на активном
> gRPC+REALITY профиле через SOCKS, а также TCP+UDP через hev/xtun.
> Aarch64-сборка остаётся для других моделей, для этого RD15 неприменима.
> Подробности — `docs/rd15-live-test-report.md` и `docs/meow-grpc-patch.md`.

Дата: 2026-12-19. Ветка: `feat/meow-transport`.

## Что собрано

- Источник: `meow-rs/meow-rs`, тег `v0.32.0`, commit
  `1409ded27b5c4c61ef68e96b4387102c9fc995d8` (закреплён в workflow по SHA).
- Workflow: `.github/workflows/meow-build.yml`, финальный запуск
  [run 50506808679](https://github.com/alexbaryshef-dot/enodia/actions/runs/50506808679)
  (предыдущие run без `mux` и без `listener-mixed` не годятся для UDP/`socks-port`
  и в репозиторий не попали).
- Цель: `aarch64-unknown-linux-musl`.
- Возможности: `vless,vless-vision,vless-encryption,hysteria2,listener-mixed,mux`
  при `--no-default-features`. REALITY и XHTTP/WS/gRPC/H2/HTTPUpgrade идут в
  составе `vless`; TUN/TProxy-инбаунды и остальные протоколы в бинарь не
  включены. `mux` (Mux.Cool) обязателен: в meow 0.32 VLESS Vision несёт UDP
  только через Mux.Cool; без него Vision-узел объявляет `udp: false`, и
  UDP ASSOCIATE через hev работать не мог бы. `listener-mixed` обязателен для
  top-level `socks-port` (meow 0.32 требует его даже для socks5); он тянет
  HTTP-listener код, но в конфиге включён только `socks-port` на 127.0.0.1.
- Профиль: `opt-level=s`, `lto=true`, `codegen-units=1`, `strip=symbols`,
  `panic=abort` (переопределение release-профиля через `CARGO_*`; в самом
  meow-rs release по умолчанию `opt-level=z`).
- Сборка статическая; `cargo-zigbuild 0.23.2`, Zig 0.13.0.

## Результат

| Параметр | Значение |
|---|---:|
| Размер сырого ELF | 11 706 656 байт (11,16 МиБ) |
| Размер UPX 5.3.1 (`-9 --best --lzma`) | **3 692 800 байт** (3,52 МиБ) |
| SHA-256 сырого ELF | `f6727915d04588a2167e5fdb9d6b68d704e232a2893c5e1abcf461f699b4af91` |
| SHA-256 UPX | `0bac35aa7aa8805902433469dfc52ebdb74943339760c52577b0063859aa81e3` |
| Формат | ELF 64-bit LSB executable, AArch64, statically linked, stripped |
| Динамический загрузчик | отсутствует (`INTERP` нет) |
| `DT_NEEDED` | отсутствуют |
| Проверка запуска | `qemu-aarch64 meow -v` → `Meow Meta 0.32.0` для сырого ELF и для UPX |

Артефакт Actions:
`meow-v0.32.0-aarch64-unknown-linux-musl-minimal` (сырой ELF, UPX-образ, их
`.sha256`, `BUILD-INFO.txt`, `UPX-INFO.txt`, версии QEMU). Скачать:
`gh run download 50506808679 --repo alexbaryshef-dot/enodia --name meow-v0.32.0-aarch64-unknown-linux-musl-minimal`.

## Сравнение с текущими бинарями Enodia (arm64, из bin-manifest.txt)

| Бинарь | Байт | МиБ |
|---|---:|---:|
| meow сырой (эта сборка) | 11 706 656 | 11,16 |
| meow UPX (кладётся в `bin/arm64/meow.user`) | 3 692 800 | 3,52 |
| xray 26.11.9 | 8 028 184 | 7,66 |
| hysteria v2.14.1 | 5 731 900 | 5,47 |
| xray + hysteria | 13 760 084 | 13,13 |

Выводы по размеру:

- Сырой ELF **больше Xray на 3 678 472 байта (≈3,51 МиБ)**. Поэтому в
  репозиторий/на роутер кладётся UPX-вариант: **3 692 800 байт**, это
  меньше Xray на 4 335 384 байта (≈4,13 МиБ) и меньше суммы Xray+Hysteria2
  на 10 067 284 байта (≈9,60 МиБ). UPX уже применяется в Enodia к другим
  бинарям; цена — распаковка при старте и возможный вклад в RSS (замер на
  живом RD15 остаётся этапом 3).
- UPX-образ проверен QEMU и `upx -t`; в рабочем виде установка использует
  именно его (`bin/arm64/meow.user`). Сырой ELF остаётся в артефакте для
  отладки/замеров.
- Это VLESS-only + Hysteria2 сборка без `full`-протоколов, дашборда,
  логирования в SQLite, TUN/TProxy. `mux` добавлен ради UDP, `listener-mixed`
  — ради `socks-port`; выкидывать их нельзя, если нужен UDP/транспорт через
  SOCKS. Дальнейшее уменьшение возможно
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
