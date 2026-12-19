# RD15 (BE3600 2.5G, armv7l): живой отчёт по meow

Дата: 2026-12-19/20 (роутер в UTC+3). Доступ: SSH root@192.168.31.1,
пароль владельца; в отчёт и коммиты не входит. VPN на момент входа был
выключен человеком (`.vpn-off`), активный transport — `xray`, активный
профиль — `sub-sbkgibt-Poland`.

> **Обновление:** найденный ниже баг gRPC исправлен локальным патчем
> `patches/meow-grpc-reslice.patch` (см. `docs/meow-grpc-patch.md`).
> Патченный ARMv7 meow пересобран в run 50510017480 и проверен на RD15:
> активный профиль **Poland (VLESS+gRPC+REALITY) заработал**.
> `api.ipify.org` вернул `144.31.2.24`; 10 МБ Cloudflare через SOCKS —
> 2.408 с, 4 152 675 Б/с (для сравнения, Xray на том же профиле в двух
> замерах: 2 033 320 и 1 540 380 Б/с); RSS meow 11 112 kB, HWM 14 708 kB,
> 3 потока. Через hev/xtun на этом же активном профиле прошли UDP DNS
> (`nslookup example.com 1.1.1.1`, в meow-логе виден UDP ASSOCIATE к
> 1.1.1.1:53 через VLESS) и TCP (`curl` → egress 144.31.2.24).
> На момент повторного входа VPN оказался **включён**; после патченого
> теста он снова включён (`vpn-toggle.sh on`), установленный Xray работает.
> Дальше по тексту — история первого теста, включая исходный баг.

## Что показал роутер

```text
uname -a: Linux XiaoQiang 5.4.213 #0 SMP PREEMPT ... armv7l GNU/Linux
BusyBox: ELF32 little-endian ARM
Features: half thumb fastmult vfp edsp neon vfpv3 tls vfpv4 idiva idivt vfpd32 lpae ...
transport=xray, активный конфиг=sub-sbkgibt-Poland
Mem: 180428 kB total, 98228 used, 56252 available
/data: 19.5M size, 15.7M used, 2.8M free (2796 kB); /tmp: 83.9M free
```

То есть фактическая архитектура — **ARMv7 hard-float**, а не aarch64.
`gh-update.sh::bin_arch()` классифицирует её как `armv7` (ELF32 ARM,
в CPU есть VFP). Активный профиль — **VLESS + gRPC + REALITY** без flow,
один outbound, routing/balancers отсутствуют. `jsonfilter` на роутере есть,
`iperf3` — нет.

Исходное состояние Enodia (`enodia-state`) сохранено локально в
`artifacts/rd15-backup/enodia-state.tgz`, временная копия на роутере
удалена. VPN в конце возвращён в исходное **выключенное** состояние.

## ARMv7-сборка

Run: [50508407411](https://github.com/alexbaryshef-dot/enodia/actions/runs/50508407411).

- target: `armv7-unknown-linux-musleabihf`;
- features те же: `vless,vless-vision,vless-encryption,hysteria2,listener-mixed,mux`;
- ELF32 ARM EABI5, hard-float ABI, `Tag_CPU_arch=v7`,
  `Tag_FP_arch=VFPv3`, статический, stripped;
- сырой ELF: 11 689 504 байт, SHA-256
  `a168781feeb104be52e0501f3a8a59b49d7a8d8b3fc0185f6cf5439cd0932a0e`;
- UPX 5.3.1: **3 797 212 байт**, SHA-256
  `efeaaaa7bf30f7a0860141d577629ccf6f3bf18e47a64fa302124b5a6de35789`;
- оба образа `qemu-arm ... -v` → `Meow Meta 0.32.0`;
- UPX-образ лежит в `bin/armv7/meow.user`, строка — в `bin-manifest.txt`.

На роутере `/tmp/enodia-meow-test -v` → `Meow Meta 0.32.0`; конвертация
активного профиля и `meow -t -d … -f …` прошли (`Configuration test passed`).

## Baseline текущего Xray

Для замера включил существующий VPN (`vpn-toggle.sh on`), затем снова
выключил; в конце состояние восстановлено.

| Метрика | Xray (профиль Poland, gRPC+REALITY) | meow (профиль Turkey, TCP+TLS+Vision) |
|---|---:|---:|
| PID-файл / RSS после прогрева | 19 232 kB | 11 416 kB |
| VmHWM | 29 188 kB | 14 708 kB |
| Потоки | 10 | 3 |
| hev RSS | 724 kB | 608 kB |
| egress IP | 144.31.2.24 | 45.139.222.10 |
| 10 МБ Cloudflare через SOCKS | 4.92 с, 2.03 МБ/с | 3.84 с, 2.60 МБ/с |

Профили находятся на разных серверах (Poland vs Turkey), поэтому скорость
**не является чистым сравнением движков**; память тоже снята на разных
транспортах. Но на ARMv7 meow оказался примерно на 8 МБ легче по RSS и
на ~14 МБ ниже по HWM, при 3 потоках против 10.

## Главная находка: gRPC в meow 0.32.0 не работает

На активном профиле Poland (VLESS + gRPC + REALITY):

- REALITY/TLS handshake до сервера проходит успешно;
- после `SOCKS5 CONNECT to api.ipify.org:443` соединение падает:

```text
proxy-to-client: grpc: write buffer changed after Pending;
AsyncWrite requires retrying with the same buffer (up=0 down=0)
```

- `curl` получает `SSL_ERROR_SYSCALL`/exit 35 и 0 байт.

Это внутренняя ошибка gRPC-транспорта meow (`crates/meow-transport/src/grpc.rs`),
а не конвертера или конфигурации. В main meow-rs после v0.32.0 исправления
в истории `grpc.rs` нет. Поэтому **текущий активный gRPC-профиль Poland
через meow работать не будет**; полная замена Xray на meow 0.32.0 для
этого провайдера не готова.

Зато профиль `sub-sbkgibt-Turkey` (VLESS + TCP + TLS + XTLS Vision)
заработал сразу: `curl --socks5-hostname 127.0.0.1:10808` вернул
`45.139.222.10`, 10 МБ скачались за 3.84 с.

## hev/xtun и UDP на RD15

hev (`/data/usr/app/enodia-bin/hev`, уже установленный) запущен вручную с
`/data/usr/app/enodia/hev.yaml`; `xtun` появился, процесс hev занимал
608 kB RSS.

Проверка шла через временные `fwmark 0x99 -> table 1099 -> default dev xtun`;
общие правила `mark-core` (`0x1 -> 1000`) и iptables/ipset Enodia не
менялись.

1. **UDP через hev:** `nslookup example.com 1.1.1.1` после временной
   метки UDP/53 на 1.1.1.1 — ответ получен (`example.com` → адреса),
   счётчики `xtun` выросли: `rx 0→1`, `tx 4→10`. Это путь
   hev → SOCKS5 UDP ASSOCIATE → meow → VLESS Vision → сервер → DNS.
2. **TCP через hev:** `curl -k https://1.1.1.1/cdn-cgi/trace` с временной
   меткой TCP/443 — `ip=45.139.222.10`, `colo=IST`, счётчики xtun
   `rx +15`, `tx +16`.
3. Временные правила/таблица/метка удалены; проверено, что их не осталось.
4. После убийства hev `xtun` исчез, `ip route show table 1099` пуст;
   DNS всё ещё разрешился напрямую (базовый fail-through при исчезнувшем
   xtun). Это не полный тест fail-open Enodia с table 1000 — он впереди.

## Хвосты и ограничения

- Временные `/tmp/enodia-meow-test*`, конвертер и тестовые логи удалены;
  meow/hev остановлены; VPN оставлен выключенным, как был при входе.
- **/data свободно 2 796 kB**, а UPX meow для armv7 — 3 797 212 байт.
  Поставить meow рядом с установленным Xray-компонентом
  (`xray.sqfs` ≈ 9.4 МБ) без удаления/освобождения места нельзя.
  Это отдельное решение: снимать Xray-компонент (потеряв
  `xray-test.sh`/валидацию) или освобождать место иначе.
- `iperf3` на роутере нет; скорость измерена `curl` 10 МБ.
- Полный этап 6 (ребут, смена транспорта, failover, слоты, DNS, сутки
  памяти) и постоянная установка компонента не выполнялись.

## Попытка интеграционного теста (не пройдена)

20.12 около 00:38 локального времени роутера была сделана попытка прогнать
именно интегрированный путь без записи в `/data`: установленный каталог
скриптов скопирован в `/tmp/enodia-stage`, поверх положены новые
`transport.sh`, `transport-meow.sh`, `meow-convert.sh`; патченый meow и hev
лежали в `/tmp/enodia-stage-bin`, а `ENODIA_DIR`/`ENODIA_BIN` указывали на
эти копии. `vpn-toggle.sh off` отработал. Прямой `transport-meow.sh up`
ожидаемо отказал (`VPN выключен вручную`) из-за `.vpn-off`.

Затем был запущен staged `vpn-toggle.sh on` с этими ENODIA_DIR/ENODIA_BIN.
Команда не завершилась; примерно в это время роутер перезагрузился
(`uptime` сброшен, сменился SSH host key). После загрузки `/tmp` очищен,
штатная установленная Enodia сама подняла Xray: `vpn_off=no`,
`transport=xray`, активный Poland, `xtun` есть, egress через SOCKS
работает. Причина ребута не установлена; в `/tmp/messages` после загрузки
есть строка `reset_reason : HLOS Panic [0x47]`, но она не обязательно
относится к последнему ребуту. Логи staged-прогона были в `/tmp` и
потеряны. Повторять этот тест без выяснения причины и без отдельного
разрешения я не стал.

Итог: **этап 6 и постоянная интеграция не пройдены**; `/data` не менялся,
роутер работает в исходной установке (Xray + hev, VPN включён).

## Успешный staged-прогон после исправления обхода endpoint (01:03–01:05)

Разбор первого staged-прогона показал настоящую причину сбоя: в
`transport-meow.sh` не была определена переменная
`APPLY_BYPASS="$ENODIA_DIR/apply-bypass.sh"`. Из-за этого `carrier_endpoint`
молча возвращался, IP VLESS-сервера не попадал в обход xtun, и meow пытался
идти к серверу через собственный туннель. В логе — тысячи
`Socks5 144.31.3.68:8443 dial error using proxy: ... Connection reset by peer`.
Это также объясняет, почему в первом staged-запуске трафик мог лавинообразно
размножаться до ребута. После исправления endpoint-bypass снова составляет
69 байт, а в успешном логе meow ошибок `Connection reset by peer` — 0.

Повторный прогон (с явного разрешения владельца; трассировка в
`/data/etc/enodia-stage6.trace`, скопирована локально):

1. `vpn-toggle.sh off` штатно снял Xray (`.vpn-off`, xtun нет, 10808 свободен).
2. Staged `transport.sh up xray` с `ENODIA_DIR=/tmp/enodia-stage`,
   `ENODIA_BIN=/tmp/enodia-stage-bin` завершился **rc=0** за ~20 с.
   `transport-meow.sh` поднял meow и hev; `transport.sh` применил общие
   `mark-core`/iptables, таблицу 1000 и `geo_first_up`.
3. `transport-meow.sh status`: `default dev xtun scope link`,
   meow pid 7681, hev pid 7982, 127.0.0.1:10808 слушает,
   egress через SOCKS — **144.31.2.24**.
4. `curl --socks5-hostname 127.0.0.1:10808 https://api.ipify.org` →
   **144.31.2.24**, rc=0.
5. `nslookup example.com 1.1.1.1` через policy-routing Enodia → адреса
   получены, rc=0; `xtun` RX 88→92 пакетов. Это UDP через общий xtun/table 1000.
6. Staged `transport.sh down xray` → **rc=0**, meow/hev остановлены,
   `meow-несущая снята -> прямой режим (fail-open)`.
7. `/tmp/enodia-stage*` удалены, после чего исходный `vpn-toggle.sh on`
   поднял уже установленный Xray (из-за нехватки RAM после прогона первый
   запуск Xray с GOMEMLIMIT=64MiB не успел за 8 с; сторож затем поднял его).
   Финальная проверка: `vpn_off=no`, `transport=xray`, 10808 слушает
   (pid 15493), xtun есть, egress 144.31.2.24. Ребутов во втором прогоне не было.

Итог этого прогона: **интегрированный staged-путь up/down через
`transport.sh` + `transport-meow.sh` + converter + patched meow + hev
работает на реальном RD15 для активного gRPC+REALITY-профиля**, включая
SOCKS TCP и UDP через xtun/table 1000. Постоянная установка компонента
в `/data` ещё не делалась (свободно ~2.6 МБ до теста; нужно освободить
место). Полный этап 6 — ребут, слоты, failover, DNS-сценарии, сутки RSS —
остаётся невыполненным. Этап 7 не начинался.
## Постоянная установка на RD15 и ребут (20.12 ~01:14–01:20)

Владелец явно разрешил удалить Xray-компонент. Сделано:

- VPN штатно выключен; `xray.sqfs` удалён после остановки Xray (освободилось
  до 11 720 kB в `/data`); образ `/tmp/enodia-img/xray` размонтирован.
- В `/data/usr/app/enodia` распакованы новые runtime-файлы ветки
  (`transport.sh`, `transport-meow.sh`, `meow-convert.sh`, `packages.sh`,
  `status.sh`, `enodia.py`, `clean.sh`, `uninstall.sh`, `SHA256SUMS`,
  `bin-manifest.txt`, `update-manifest.txt`, `web/assets/panel.js`,
  `web/cgi-bin/{status,data}`).
- Патченый ARMv7 meow скопирован в `/data/usr/app/enodia-bin/meow`
  (3 795 804 байт, SHA-256 `5b3b8c2b…f3f081`); Xray-бинарника на роутере
  больше нет. После установки `/data` свободно 6 112 kB, после ребута —
  6 100 kB.
- `transport.sh engine get` → `meow`; `transport.sh ready xray` → rc=0;
  `transport.sh list` → `xray`; `vpn-toggle.sh on` → rc=0.
- Сразу после включения: meow PID 7825, hev PID 8171, 10808 слушает meow,
  table 1000 `default dev xtun`, egress через SOCKS `144.31.2.24`,
  `nslookup example.com 1.1.1.1` успешно.

**Проверка ребутом:** роутер перезагружен; uptime сброшен. Через ~124 с
после загрузки автоматически, без ручного запуска:

- `vpn_off=no`, `transport=xray`, `engine=meow`;
- meow PID 21243, hev PID 21538, 127.0.0.1:10808 слушает meow;
- table 1000 — `default dev xtun`, xtun существует;
- `curl --socks5-hostname 127.0.0.1:10808 https://api.ipify.org` →
  144.31.2.24; `nslookup example.com 1.1.1.1` успешно;
- `transport.sh ready xray` → 0, `transport.sh health xray` → 0;
- meow RSS 15 556 kB, HWM 18 440 kB, 2 потока; hev RSS 824 kB;
- счётчики xtun после загрузки уже 27 226 RX / 11 634 TX пакетов —
  трафик реально идёт через meow.

`xray.sqfs` отсутствует; SHA-256 meow совпадает с артефактом. Это уже не
staged-копия, а постоянная установка с автоматическим стартом после ребута.
Не проверены пока: слоты, failover, смена транспорта, полный fail-open после
постоянной установки и суточный RSS. Этап 7 (Hysteria2) не начинался.
