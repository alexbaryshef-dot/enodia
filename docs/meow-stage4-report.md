# meow-транспорт и конвертер: отчёт этапа 4

Дата: 2026-12-19. Ветка: `feat/meow-transport`.

## Что добавлено

- `transport-meow.sh` — плагин несущей по контракту `transport-hy2.sh` /
  `xray-transport.sh`: `up|down|cold|status|health|failover|dns|endpoint|
  selection-release|slot-up|slot-down|slot-health|slot-iface`.
  SOCKS только на `127.0.0.1:10808` (слоты — `10830+id`), hev строит `xtun`,
  default в table 1000 ставит сам плагин; `mark-core.sh`, `ipt-lib.sh`, awg и
  общие iptables/ipset-правила не меняются. `down` снимает только свою
  несущую — fail-open.
- `meow-convert.sh` — преобразователь простого Xray VLESS JSON в Clash/YAML
  для meow. Служебные режимы: `xray <json> <out.yaml> [port]`,
  `check <json>`, `link <vless://…> <out.yaml> [port]`,
  `subscription <links-file> <out-dir> [prefix] [port]`.
  Из Xray JSON берутся только `vless` outbounds; профили с несколькими
  outbounds, routing, balancers или observatory отвергаются — их должен
  продолжать исполнять Xray. В YAML нет `tun:`, `tproxy-port`, `redir-port`,
  `routing-mark`; только top-level `socks-port` на `127.0.0.1` и `MATCH,proxy`.
- `.github/workflows/meow-static-tests.yml` — POSIX-синтаксис изменённых
  файлов и функциональные проверки `link`/`subscription` на Ubuntu.

## Как встраивается в существующую модель

Выбран вариант «заменить движок под существующим transport id `xray`», а не
добавлять второй одновременный транспорт:

- конфиги остаются в `xray-configs/*.json`, активный — `xray.json` и
  `.xray-active`;
- выбор сервера, selection journal, failover-кандидаты, серверные проверки
  Xray, панель «Серверы» и слоты `xray/<имя>` работают без смены формата;
- при старте `transport-meow.sh` конвертирует выбранный Xray JSON в
  `/tmp/enodia-meow*.yaml` и запускает meow; полный Xray JSON с
  routing/balancers в meow не переносится и отвергается конвертером;
- Xray-бинарь пока остаётся для проверки/валидации профилей (`xray-test.sh`,
  `xp_prepare`), поэтому это замена **рантайма**, а не удаление Xray с флеша;
- сам выбор движка и регистрация компонента сделаны в этапе 5.

## Запуск meow

- Команда: `meow -d /tmp/enodia-meow-home -f /tmp/enodia-meow.yaml`; слот:
  отдельный `/tmp/enodia-meow-s<id>.yaml`, home и pid/log на слот.
- Конфиг перед запуском проверяется `meow -t`; ошибка не оставляет старую
  несущую включённой (up при неудаче откатывается в fail-open).
- Низкопамятные переменные: `MIMALLOC_ALLOW_THP=0`,
  `MIMALLOC_PURGE_DELAY=0`, `MIMALLOC_GENERIC_COLLECT=100`,
  `TOKIO_WORKER_THREADS=1` (переопределяется `MEOW_WORKERS`).
- `meow` запускается без TUN/TProxy-ключей; его слушатель только localhost.
  hev, endpoint-bypass, DNS-сид и fail-open — те же, что у Hysteria2.

## Ограничения и что не проверено

- **Живой тест этапа 3 не выполнен**: доступа к RD15 по SSH не было
  предоставлено (SSH-клиента/алиаса в окружении нет). Не проверены на
  железе: запуск на ядре 4.4, UDP ASSOCIATE через hev/meow, TUN, RSS и
  iperf3. Это остаётся блокером перед включением по умолчанию; код пока
  является opt-in через установку компонента meow.
- `xray-test.sh`/`xray-batch.sh`/`xp_prepare` по-прежнему требуют Xray
  бинарь. Без него панель сможет работать только с уже готовыми конфигами,
  но проверка/импорт новых серверов деградируют.
- Конвертер принимает только простые VLESS-профили; VMess/Trojan/SS и
  полные Xray routing/balancers остаются на Xray.
- XHTTP meow 0.32 поддерживает только `stream-one`; конвертер переводит
  `auto`/пустое значение в `stream-one` (Xray для не-REALITY обычно выбирает
  `packet-up`). Это допустимо не для всех серверов — проверять на живом узле.
- VLESS Vision без `mux` не нёс бы UDP; поэтому бинарь пересобран с
  `mux` (см. `docs/meow-build-report.md`).
