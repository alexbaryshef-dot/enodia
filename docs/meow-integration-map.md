# meow-rs как SOCKS5-несущая Enodia — карта интеграции (этап 1)

Дата: 2026-12-19. Ветка: `feat/meow-transport`. База: `main` форка
`alexbaryshef-dot/enodia`, коммит `76d3419` (родитель — `Axel173/enodia`).

Цель работы: заменить Xray (и, после проверки, Hysteria2) на meow-rs в роли
поставщика локального SOCKS5 на `127.0.0.1:10808`. Общая маркировка
`iptables`/`ipset`/`ip rule fwmark 0x1 -> table 1000`, `mark-core.sh`,
`ipt-lib.sh` и AmneziaWG не меняются.

Этот документ — только результат разведки этапа 1. Код плагина и сборка
описаны в следующих отчётах.

## 1. Целевая машина и ограничения

По условию заказчика: Xiaomi BE3600 2.5G (RD15), Qualcomm IPQ5312, 2× Cortex-A53,
aarch64, ядро 4.4, iptables, около 20 МБ `/data`; nftables, вероятно, нет.
Цель сборки — `aarch64-unknown-linux-musl`.

В самом дереве Enodia есть места, где BE3600 описан как ARMv7/32-битный
userspace (например, `transport-hy2.sh:39`, `docs/routers/be3600.md`).
`gh-update.sh:bin_arch()` выбирает архитектуру по ELF-классу `/bin/busybox`, а не
по `uname -m`; `enodia.py` так же различает arm64 и armv7. Это расхождение
нужно проверить на живом RD15 до установки:

```sh
head -c 20 /bin/busybox | od -An -tx1 | head -n1
uname -m
```

Для этапа 2 собираем ровно заказанный `aarch64-unknown-linux-musl`. Если
`/bin/busybox` окажется 32-битным ELF, понадобится отдельная сборка
`armv7-unknown-linux-musleabihf` (у meow-rs она есть в матрице релиза).

## 2. Контракт несущей и общая маркировка

`transport.sh` — оркестратор. Плагин несущей не владеет общими правилами
маркировки; он поднимает только свой SOCKS-провайдер, `hev`, маршрут
`default dev xtun table 1000`, при необходимости — DNS и проверки.

- `transport.sh:78-91` — `REGISTRY="awg xray hy2 byedpi trusttunnel"`,
  `SELECTABLE="$REGISTRY zapret"`; порядок реестра задаёт приоритет
  автоматического cross-failover.
- `transport.sh:120-132` — `plugin_for()`: имя транспорта → путь к
  `transport-*.sh` (у Xray исторически `xray-transport.sh`).
- `transport.sh:159-218` — `transport_ready()` и `transport_installed()`:
  проверка плагина, бинарей, активного конфига. Для «альтов» нужен и бинарь,
  и непустой секретный конфиг.
- `transport.sh:276-303` — `cmd_require_config()`: для `xray` — каталог
  `xray-configs/*.json`, активный `xray.json`, указатель `.xray-active`; для
  `hy2` — `hy2-configs/*.yaml`, `hysteria.yaml`, `.hy2-active`.
- `transport.sh:497-512` — `cmd_up()`: `apply_marking`, дорога до сервера,
  затем `sh <plugin> up`.
- `transport.sh:570+` — `cmd_switch()`: единственная точка перехода
  «down старой несущей → up новой», под `SWITCH_LOCK`.
- `transport.sh:1096-1135` — `cmd_dns()`: делегирует `dns` активному плагину
  (DoH/DoT и смена резолвера переигрываются без перезапуска несущей).
- `transport.sh:1199-1255` — `_slot_dispatch()`: `slot-up|slot-down|slot-health|
  slot-iface|slot-probe|slot-rebind|slot-age`; `SLOT_CAPABLE` —
  `transport.sh:452`.
- `transport.sh:1315+` — `slots-up/down`; `mark-core.sh` переигрывается
  после изменения слотов.

Типовой плагин (шаблон — `transport-hy2.sh`) обязан поддержать:

```
up | down | cold | status | health | failover | dns
slot-up <id> <cfg> | slot-down <id> | slot-health <id> | slot-iface <id>
```

и, при необходимости выбора сервера, `selection-release`. Xray и Hysteria2
начинают `up/health/failover/slot-*` через `carrier_run` из `daemon-lib.sh`;
это защищает от гонки с ручным выключением VPN и снимает несущую
снимает несущую при ошибке.

### Fail-open

Вся доставка помеченного трафика держится на `default dev xtun table 1000`
(`transport-hy2.sh:534-542`, `slot-tun-lib.sh:283-306`). Если `xtun` исчез,
таблица теряет default, fwmark-трафик падает в `main` и идёт напрямую.
Плагин не должен:

- ставить `blackhole`/reject в table 1000;
- менять `mark-core.sh`, `ipt-lib.sh` или правила `iptables`/`ipset`;
- оставлять `default` на удалённом устройстве после `down`.

`down` снимает только свою несущую; выбор следующего транспорта — дело
оркестратора.

## 3. hev, xtun и порт 10808

- `hev.yaml` — общий шаблон: TUN `xtun`, MTU 8500, IPv4 `198.18.0.1`,
  `socks5.address: 127.0.0.1`, `port: 10808`, `udp: 'udp'`, лог
  `/tmp/enodia-hev.log`.
- `slot-tun-lib.sh:55-108` — `hev_main_yaml()` пишет копию
  `$ENODIA_STATE/hev-main.yaml` и добавляет `max-session-count`; именно её
  получает процесс hev. `hev.yaml` в репозитории — исходный шаблон.
- `slot-tun-lib.sh:140-163` — `slot_hev_render()`: для слота id 2..7
  создаются `xtun<id>`, IPv4 `198.18.<id>.1`, SOCKS-порт
  `10830 + id` (2 → 10832), `hev-s<id>.yaml`, логи `/tmp/enodia-hev-s<id>.log`.
- `slot-tun-lib.sh:170-224` — `slot_wait_socks()`, `slot_socks_is_ours()`:
  «порт слушает» недостаточно, проверяется владелец через `netstat -p` или
  inode сокета в `/proc`.
- `slot-tun-lib.sh:228-243` — `slot_hev_up()`; `slot-tun-lib.sh:251-268` —
  `hev_stop()`, `slot_hev_down()`; `hev_remove_tun()`.
- `transport-hy2.sh:306-353` — образец `start_daemons`: проверить бинари и
  конфиг, освободить порт от чужого процесса, запустить провайдер SOCKS,
  дождаться именно своего слушателя, запустить hev, дождаться `xtun`.
- `transport-hy2.sh:354-368` — `stop_daemons`: остановить hev и провайдер,
  удалить `xtun`/пидфайлы, снять DNS-сид и endpoint-bypass.
- `transport-hy2.sh:534-542` — `apply_hy2_routing`: `ip link set xtun up`,
  два правила `FORWARD` на `xtun`, `ip route replace default dev xtun table 1000`.
- `transport-hy2.sh:612-625` — `health`: жив провайдер, жив hev, есть `xtun`,
  egress-проба через SOCKS, затем `hev_path_check`.

Для meow обязательны тот же `hev.yaml`, тот же порт 10808 и та же схема
«meow — SOCKS5-провайдер, hev — tun2socks». Конфиг meow не должен содержать
`tun:`, `tproxy-port`, `redir-port` и не должен сам ставить правила
firewall; единственный вход — локальный `mixed`/`socks5` listener.

## 4. Где рождается Xray JSON

Xray JSON — не только внутренний формат: это формат хранения, импорта,
редактирования и экспорта серверов.

### 4.1. Панель в браузере

`web/assets/panel.js`:

- `8278+` — парсеры `vless://`, `vmess://`, `trojan://`, `ss://` и т.п.;
  `parseXrayLink` / `parseVless` собирают параметры сервера.
- `8449-8493` — `xrayJson(p)`: единственный браузерный генератор Xray JSON.
  Создаёт `inbounds: [{protocol:"socks", listen:"127.0.0.1", port:10808,
  settings:{udp:true}}]`, один `outbounds` (`proxy`) с нужными
  `settings`/`streamSettings`, `log.access=none`.
- `8495-8514+` — `xrayViewParams(view, raw)`: обратное чтение Xray JSON в
  параметры формы.
- `8584-8664` — `xrayQuery/xrayLink/xrayLinkOf`, `hy2Link/hy2LinkOf`:
  экспорт обратно в ссылки; `xrayLoss/hy2Loss` — проверка потерь при
  преобразовании.
- `18806-19130` — экран «Серверы и конфиги»: вкладки `Xray`, `Hysteria2`,
  `AmneziaWG`, `TrustTunnel`; добавление ссылок/файлов; `TPT_ORDER`,
  `TNAMES`, `TPT_LABEL`; `xrayMeta`/`hy2Meta`.
- `19740+` — формы редактирования Xray/Hysteria2 (`xrayFormHtml`, `hy2FormHtml`).
- В `panel.js` есть готовые JSON-примеры и парсеры Xray routing для экрана
  импорта правил; их нельзя считать поддержкой Xray-правил со стороны meow.

Результат `xrayJson(p)` уходит на роутер через CGI и сохраняется как
`$ENODIA_STATE/xray-configs/<имя>.json`.

### 4.2. Подписки на роутере

- `subs-lib.sh` — только закачка/HTTP-гарды/учёт подписки. Генерации Xray
  JSON здесь нет.
- `subs-import.sh:878-886` — `parse_any`: `hy2://` → `parse_hy2`, остальное
  (включая `vless://`) → общий `parse_link`.
- `subs-import.sh:889-958` — `emit_cfg()`: серверный генератор Xray JSON
  (зеркало `xrayJson` из браузера). Создаёт SOCKS-инбаунд 127.0.0.1:10808 с
  UDP и outbound `proxy`; `access:none`.
- `subs-import.sh:961-970` — `FAMS="xray hy2 awg"` и `fam_set()`; единая
  таблица семейств/расширений/активных файлов.
- `subs-import.sh:1203-1220` — `put_server()`: `hy2` → `emit_hy2` в
  `hy2-configs/*.yaml`; `awg` → `.conf`; остальные протоколы →
  `emit_cfg`/готовый профиль в `xray-configs/*.json`.
- `subs-import.sh:1357-1390` — разбор списка ссылок.
- `subs-import.sh:1394-1492` — разбор JSON-подписок: каждый элемент — полный
  Xray-профиль, проверяется через `xp_prepare`, сохраняется как отдельный
  Xray JSON (`P_PROTO=xray`, `P_PROFILE`).
- `subs-import.sh:1639+` — `refresh_active()` обновляет живой конфиг, если
  обновился активный сервер.

Важно для замены: подписка трактует VLESS как семейство `xray`, а не как
отдельный протокол. Внедрение meow потребует либо нового семейства meow
для простых ссылок, либо конвертера Xray JSON → Clash YAML на границе.

### 4.3. Подготовка и запуск Xray

- `xray-profile-lib.sh:168-456` — `xp_sanitize_base()`: разбор полного
  Xray JSON, чистка/замена inbounds на один SOCKS, настройка лога, проверка
  транспортов. `xp_runtime()` (`:646-649`) — главная точка получения
  runtime-конфига Xray.
- `xray-profile-lib.sh:458-637` — `xp_add_redirect()`: для TCP с LAN
  добавляет `dokodemo-door` с `followRedirect`/`tproxy:redirect` (порты
  10901..10907).
- `xray-profile-lib.sh` также содержит `xp_prepare` (проверка профиля Xray,
  вызов `xray -test`/geo-логика), `xp_profile_rows`, `xp_pool`, `xp_members`,
  `xp_asset_dir` и др. — это Xray-специфичный слой, который нельзя просто
  передать meow.
- `xray-transport.sh`:
  - `:81-89` — пути (`xray`, `xray.json`, pid `/tmp/enodia-xray.pid`, log
    `/tmp/xray.log`);
  - `:204-212` — `access_off()` переписывает конфиг через `xp_runtime`
    (выключение access-лога);
  - `:261-266` — `xray_go_cap()`: `GOMEMLIMIT` через `net-tune.sh`;
  - `:494-497` — запуск через `start-stop-daemon -b` с `exec xray run -c`;
  - `:509-543` — redirect-запуск: `xp_runtime` с redirect-инбаундами,
    отдельный runtime-файл и правила перенаправления;
  - `:631-697` — `spawn_xray`, `start_daemons`;
  - `:699-737` — `stop_xray/stop_daemons`;
  - `:739-806` — `restart_xray`;
  - `:821-958` — `cmd_failover`;
  - `:1118-1135` — слот: `xray-s<id>.json`, `slot_gen_conf` снова через
    `xp_runtime` на порт слота;
  - `:1190-1230` — `cmd_slot_up/down/health`.
- `xray-test.sh` — отдельный тестовый/скоростной рантайм Xray на временных
  портах 10812..10819; использует `xp_runtime` (`:416`) и `xray` бинарь.
- `xray-batch.sh` — пакетная проверка нескольких Xray-конфигов одним
  процессом (`xb_config`, `xray-test.sh egress batch`).
- `transport.sh` вызывает `xray-transport.sh` через `plugin_for`; при
  включённом `xray-tcp` часть LAN-трафика может идти не через hev, а через
  redirect-инбаунды Xray (`net-tune.sh`, `xray-profile-lib.sh`). У meow такого
  пути нет; для него остаётся только схема `meow -> hev -> xtun`.

### 4.4. Семейства конфигов и «активный» сервер

| Транспорт | Каталог пула | Активный файл | Указатель |
|---|---|---|---|
| awg | `configs/*.conf` | `awg.conf` | `.active` |
| xray | `xray-configs/*.json` | `xray.json` | `.xray-active` |
| hy2 | `hy2-configs/*.yaml` | `hysteria.yaml` | `.hy2-active` |
| trusttunnel | `trusttunnel-configs/*.toml` | — | `.trusttunnel-active` |

`transport.sh:cmd_require_config`, `selection-journal.sh`, `label-lib.sh`,
`slots.sh`, `server-checks-lib.sh`, `server-ranking.sh`, `udp-check.sh`,
`status.sh`, `switch-vpn.sh` и CGI-скрипты знают эти имена/расширения
явными `case`. Это основной источник работы при добавлении нового
семейства.

## 5. Где регистрируются бинари

### 5.1. Артефакты и доставка

- `bin/<arch>/<name>.user` — бинарь в репозитории; `arch` = `arm64` или
  `armv7`/`armv7sf` (`enodia.py:328-377`, `gh-update.sh:719-768`).
- `bin-manifest.txt` — TSV: `имя<TAB>арка<TAB>байты<TAB>версия<TAB>sha256`.
  Генерируется из реальных файлов; едет в подписанном пакете кода и служит
  единственным источником SHA-256 для `gh-update.sh fetch-bin`.
- `update-manifest.txt` — состав подписанного пакета кода. Сюда входят
  `bin-manifest.txt`, скрипты, `hev.yaml`, CGI и ассеты панели. Новый
  `transport-meow.sh` и его библиотеки обязаны быть добавлены сюда, иначе
  не доедут обновлением.
- `gh-update.sh` — общий загрузчик/верификатор; специального кода под
  каждый протокол нет. Нужны только строки в манифесте и наличие
  `bin/arm64/meow.user` (плюс, при необходимости, armv7).
- `.github/workflows` на момент базы содержит только `docs.yml`. Для
  сборки meow нужно добавить отдельный workflow.

### 5.2. Компоненты панели (`packages.sh`)

Компонент — не бинарь, а связка. Новый транспорт нужно провести минимум
через:

- `PKGS` (`packages.sh:110`) — список известных компонентов;
- `pkg_label()`, `pkg_own()`, `pkg_shared()` (`:120-135`) — метка, свои и
  общие бинари (у xray/hy2 общие `hev` и `stun-probe`);
- `rst_owner`/ветки определения владельца процесса (`:300-318`, `:342+`) —
  pid-файлы `meow`, `meow-s<id>` и правила «main»/«slot»;
- `pkg_pids()` (`:1634-1637`) — pid-файлы для остановки осиротевшего
  демона при снятии;
- `pkg_files()/have_bin()` и логика установки/снятия/обновления;
- места, где `xray|hy2` перечислены как «альтернативные» транспорты с
  общим hev (`packages.sh:133`, `:306-312`, `:1635`).

Проверить также `proto-install.sh` (старые наборы `awg-xray`, `awg-hy2`,
`awg-byedpi`; `have_xray/have_hy2`, выбор `WANT_ALT`). Это legacy-путь, но
он всё ещё перечисляет протоколы и может использоваться старыми
установщиками.

### 5.3. Готовность и жизненный цикл на роутере

- `transport.sh transport_installed()` (`:193-218`) — `[ -x "$(bin_path xray)" ]`,
  `[ -x "$(bin_path hysteria)" ]`;
- `transport_ready()` (`:160-183`) — наличие активного конфига;
- `slot_ready()` (`:453-475`) — наличие бинаря, hev и хотя бы одного
  конфига в пуле;
- `mem_carrier_pid()/mem_release_kib()` (`:359-391`) — Xray/Hysteria
  учитываются в памяти как процессы с известными pid-файлами;
- `clean.sh:250-283` — `RAM_LOGS`/`RAM_LOGS_SLOT`: имена логов в `/tmp` для
  очистки ОЗУ;
- `uninstall.sh:172` — `DAEMONS` (xray, hysteria, hev, …), `:225-249` —
  логи/пидфайлы/временные конфиги; добавить meow-процессы, логи, пидфайлы;
- `enodia.py:328-361` — `BIN_NAMES` (белый список бинарей в установочном
  пакете ПК); `:1525` — `BIN_PROBE`; `:389` — `BOOTSTRAP_BINS` (meow не
  обязан быть в бутстрапе); `:1784-1816` — отображение активного
  транспорта в шапке; `:3350-3356` — fallback-список логов на ПК.

## 6. Где выбирается протокол

1. **Роутер:** `$ENODIA_STATE/.transport` — имя активной несущей
   (`awg|xray|hy2|trusttunnel|byedpi|zapret`). Читается `transport.sh:active`,
   пишется плагином в `up` и оркестратором в `switch`.
2. **`transport.sh`:** `REGISTRY` (авто-cross), `SELECTABLE` (ручной выбор),
   `MARKING` (умеет ли нести трафик по марке), `plugin_for`, `cmd_label`,
   `transport_ready`, `SLOT_CAPABLE`. Для нового имени здесь должно быть
   несколько явных строк, иначе UI его не предложит, а cross его не увидит.
3. **Панель:** `web/cgi-bin/data` (`installed:{awg,xray,hy2,...}`, `ready`),
   `web/cgi-bin/list` (списки серверов по семействам),
   `web/cgi-bin/action` (`switch_xray`, `switch_hy2`, `set_server`,
   `set_xray_server`, `set_hy2_server`, `del_*`, `upload_config`,
   `test_xray_server`, `speedtest_xray_server`, `xray_batch` и т.п.);
   `panel.js`: `TNAMES`, `TPT_ORDER`, вкладки, формы, `switch_*`.
4. **Серверные операции:** `subs-import.sh` выбирает семейство по
   `P_PROTO`; `xray-test.sh`/`xray-batch.sh` тестируют Xray; `xray-transport.sh`
   выбирает Xray runtime. Это самые связанные с Xray места.
5. **DNS:** активный транспорт получает `dns`-верб через
   `transport.sh cmd_dns`; Xray/Hysteria2 вызывают `doh_apply_dns`/
   `dns_marked_upstream`. Meow-плагин должен повторить эту обвязку, не
   отдавая DNS настройкам meow.

## 7. Что это значит для meow-транспорта

### 7.1. Что можно переиспользовать без изменений

- `hev.yaml`, `hev_main_yaml`, `slot-tun-lib.sh`, `hev_path_check`,
  маршрутизацию `apply_*_routing`, `ct_flush`, `carrier_run`, checkpoint
  `hev_dead_*`, `mark-core.sh` (не трогать), `ipt-lib.sh` (не трогать),
  AmneziaWG (не трогать).
- Общую структуру `transport-hy2.sh`: это ближайший шаблон, поскольку он,
  как и meow, является SOCKS-провайдером для hev, а не Xray-redirect.
- `net-tune.sh` в части `memlimit-env`: meow — не Go, `GOMEMLIMIT` ему не
  нужен; ограничивать память нужно иначе (mimalloc, число потоков, при
  необходимости — общий RAM-контроль Enodia). Это отдельное решение для
  этапа 4.

### 7.2. Что придётся добавить

1. **Новое имя транспорта** (предварительно `meow`) в `REGISTRY`,
   `SELECTABLE`, `MARKING`, `SLOT_CAPABLE`, `plugin_for`, `transport_ready`,
   `transport_installed`, `cmd_require_config`, `cmd_label`,
   `mem_carrier_pid`, `slots.sh`, `packages.sh`, панели и установщике.
2. **Новое семейство конфигов** (предварительно):
   - пул `$ENODIA_STATE/meow-configs/*.yaml` (Clash/YAML, пригодный для meow);
   - активный `$ENODIA_STATE/meow.yaml` и указатель `.meow-active`;
   - слоты `meow-s<id>.yaml` с SOCKS-портом `10830 + id`;
   - pid/log: `/tmp/enodia-meow.pid`, `/tmp/enodia-meow.log`,
     `/tmp/enodia-meow-s<id>.pid`, `/tmp/enodia-meow-s<id>.log`.
3. **Конвертер** простых VLESS-ссылок и подписок в Clash YAML для meow
   (этап 4). Сейчас готовый Xray JSON из браузера/`subs-import.sh` не
   является конфигом meow.
4. **Плагин `transport-meow.sh`** по контракту `transport-hy2.sh`:
   запуск meow только с локальным `mixed`/`socks5`-листенером на 10808
   (слот — на своём порту), без `tun:`, `tproxy-port`, `redir-port`;
   запуск hev после готовности SOCKS; проверки/health/failover/слоты.
5. **Интеграция панели/веб-CGI** или, на первом этапе, узкая поддержка
   meow без ломки Xray-ветки. Полные Xray-профили с произвольными
   outbounds/routing/balancers через meow неисполнимы: для них нужен
   fallback на Xray либо явный отказ.

### 7.3. Главный технический риск

Meow слушает SOCKS5 (включая UDP ASSOCIATE, заявленный в README), hev
использует SOCKS5 TCP + UDP. До интеграции нужно на живом RD15 проверить:

1. `curl --socks5-hostname 127.0.0.1:10808` — TCP через VLESS-узел;
2. UDP ASSOCIATE через hev/xtun (именно этот путь использует Enodia для
   DNS/UDP клиентов);
3. появление `xtun`, `ip route get` и фактическую передачу UDP через
   VLESS (например, QUIC/iperf3 UDP или DNS-запрос через xtun);
4. RSS meow и hev, общий RSS до/после против Xray, iperf3 TCP/UDP.

Если UDP ASSOCIATE не заработает, по условию задачи этап 3/интеграция
останавливаются и фиксируется причина.

## 8. Открытые вопросы к этапу 2

- Подтвердить архитектуру userspace RD15 на живом устройстве.
- Зафиксировать commit meow-rs: `v0.32.0`
  (`1409ded27b5c4c61ef68e96b4387102c9fc995d8`).
- Собрать aarch64 musl с минимальным набором возможностей:
  VLESS (Reality/Vision/XHTTP), при необходимости VLESS encryption,
  Hysteria2, SOCKS5 listener. Проверить фактический размер и отсутствие
  динамических зависимостей; сравнить с официальным релизом.
- Проверить, что бинарь запускается на ядре 4.4 (статический musl — ещё не
  доказательство совместимости с ядром).

