# Интеграция meow в Enodia: отчёт этапа 5

Дата: 2026-12-19. Ветка: `feat/meow-transport`.

## Модель интеграции

Чтобы не ломать существующую сложную машину выбора серверов, слотов и
watchdog, сохранён transport id `xray` и его конфигурационный слой
(`xray-configs/*.json`, `xray.json`, `.xray-active`, selection journal).
Меняется **движок**, исполняющий этот транспорт:

- `transport.sh vless_engine` возвращает `meow`, если установлен бинарь meow
  и `.vless-engine` не равен явно `xray`; иначе `xray`;
- `transport.sh plugin_for xray` направляет на `transport-meow.sh` или
  `xray-transport.sh`;
- `transport.sh transport_installed/ready/slot_ready/label/mem_carrier_pid`
  используют выбранный движок; `transport.sh engine get|set xray|meow|auto`
  позволяет закрепить движок вручную;
- `cmd_require_config xray choose` больше не отвергает H2-профиль, когда
  выбран meow (Xray-движок проверку сохраняет).

Это замена рантайма. Xray-бинарь пока остаётся штатным валидатором/тестовым
движком (`xp_prepare`, `xray-test.sh`); поэтому в `xray`-компоненте он не
удалён. Полное удаление Xray и перевод тестов на meow — отдельная задача
после живых тестов.

## Компонент и учёт

- `packages.sh`: в `PKGS` добавлен компонент `meow` (метка `Meow`), свои
  бинари — `meow`, общие — `hev stun-probe`; pid-файл
  `/tmp/enodia-meow.pid`. Для активной meow-механи под transport id `xray`
  перезапуск/сканирование процессов относят `meow` (main) и `meow-s<id>`
  (слоты) к компоненту meow; старые Xray-процессы остаются на месте как
  резерв.
- `bin-manifest.txt`: `meow arm64 3583096 0.32.0 <sha>`,
  `bin/arm64/meow.user` — UPX-образ (QEMU-проверен).
- `update-manifest.txt`: добавлены `meow-convert.sh`, `transport-meow.sh`.
- `enodia.py`: `meow.user` в `BIN_NAMES`, `meow` в `BIN_PROBE`, лог
  `enodia-meow` в fallback-списке ПК.
- `clean.sh`: `enodia-meow` в `RAM_LOGS` и `RAM_LOGS_SLOT`.
- `uninstall.sh`: `meow` в `DAEMONS`; `/tmp/enodia-*` уже покрывает
  meow-логи/пиды/временные YAML.

## Панель и наблюдаемость

- `web/cgi-bin/status`: при активном transport id `xray` и движке meow
  `proto_label` становится `Meow` (проверяется `.vless-engine` и наличие
  бинаря).
- `web/assets/panel.js`: в `paint()` подпись `xray` в меню/действиях
  становится `Meow`, если CGI сообщает `proto_label`, начинающийся с `Meow`.
- `web/cgi-bin/data`: в `installed` добавлен бул `meow`.
- Компонент появляется в существующем экране «Компоненты» автоматически:
  экран строит список из `packages.sh list`.
- `status.sh` (CLI) показывает Meow, pid-файл meow и выходной IP через
  общий socks, если движок meow; форма бинаря — `meow`.

## Ручное управление движком

```sh
sh transport.sh engine get          # meow|xray
sh transport.sh engine set xray     # закрепить старый Xray (полные профили)
sh transport.sh engine set meow     # opt-in meow (если бинарь установлен)
sh transport.sh engine set auto     # вернуть автоопределение
sh transport.sh restart             # применить выбор; активная несущая перезапустится
```

`auto` (файла `.vless-engine` нет) выбирает meow, когда установлен его
компонент; без meow — Xray. Это осознанно opt-in по установке компонента:
не устанавливайте `Meow` на роутере, которому нужны полные Xray-профили с
routing/balancers, либо сразу закрепите `.vless-engine=xray`.

## Границы изменений

- `mark-core.sh`, `ipt-lib.sh`, awg-скрипты, `hev.yaml` и общая маркировка
  не изменялись.
- Новый плагин не создаёт своих iptables/ipset/fwmark-правил: он использует
  те же `ipt_top FORWARD`, `ip route ... table 1000`, endpoint-bypass и DNS,
  что и Hysteria2/Xray. При исчезновении xtun default из table 1000 уходит
  вместе с устройством — fail-open.
- Полный живой прогон этапов 3 и 6 не выполнялся: доступа к RD15 по SSH не
  было. Статические проверки — в `Meow integration static tests`
  (run 50505849537 на commit `e7adcdd`).

