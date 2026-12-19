# RD15: живая проверка meow (этапы 3 и 6) — чек-лист

Статус: **частично выполнено 19–20.12.2026** на живом RD15 (SSH с разрешения
владельца). Пройдены ARMv7-сборка, `meow -v/-t`, manual-подъём на 10808,
TCP через SOCKS, hev/xtun и TCP+UDP через xtun на профиле VLESS TCP+TLS+Vision.
Найденный баг gRPC в meow 0.32.0 исправлен локальным патчем и перепроверен
на активном VLESS gRPC+REALITY; подробности в `docs/rd15-live-test-report.md`
и `docs/meow-grpc-patch.md`. Повторный staged-прогон 20.12 01:04 после
исправления `APPLY_BYPASS` прошёл: `transport.sh up/down` rc=0, TCP SOCKS
и UDP DNS через xtun/table 1000. 20.12 выполнена постоянная установка с
удалением `xray.sqfs`; ребут пройден, meow поднялся автоматически
(`engine=meow`, xtun/table 1000, egress/health OK). Команды ниже
остаются планом для постоянной интеграции и оставшихся сценариев этапа 6;
они меняют активную несущую — не запускайте вслепую.

## 0. Перед началом

- Архитектура подтверждена: `uname -m = armv7l`, BusyBox ELF32 ARM, CPU VFPv4;
  нужная сборка — `bin/armv7/meow.user` (armv7-unknown-linux-musleabihf).
- Зафиксировать исходное: `sh transport.sh active`, PIDs, `ip route show table
  1000`, `ip -s link show xtun`, `free`, `df -h /data`.
- Убедиться, что установлен Xray-компонент (он нужен для проверки профилей и
  отката) и установлен `Meow` (панель → Роутер → Компоненты). После установки
  `sh transport.sh engine get` должен вернуть `meow`.
- Откат в любой момент: `sh transport.sh engine set xray && sh transport.sh
  restart`; либо удалить `.vless-engine` (автовыбор) и перезапустить.

## 1. Первый подъём и TCP

```sh
sh transport.sh engine set meow
sh transport.sh restart                    # берёт switch lock и перезапускает несущую
ip -o link show xtun
netstat -ltnp | grep 127.0.0.1:10808
curl --socks5-hostname 127.0.0.1:10808 -sS --max-time 15 https://api.ipify.org
```

Ожидается: `meow` и `hev` живы, `xtun` создан, SOCKS отвечает, default в
table 1000 ведёт на `xtun`, внешний IP — выход VLESS-сервера.

Если `meow -t`/конвертер отказал: смотреть `/tmp/enodia-meow.log`; это
скорее всего неподдерживаемый полный Xray-профиль — вернуть
`engine set xray`.

## 2. UDP через hev — главный риск

Проверка идёт по временной метке 0x99 и временной table 1099; рабочая
маркировка 0x1 → table 1000 не меняется. На время теста meow уже активен.

```sh
ip -s link show xtun
ip route replace default dev xtun table 1099
ip rule add pref 98 fwmark 0x99 lookup 1099
iptables -w -t mangle -I OUTPUT 1 -d 1.1.1.1 -p udp --dport 53 -j MARK --set-mark 0x99
nslookup example.com 1.1.1.1
ip -s link show xtun

# убрать временные правила всегда, даже при ошибке:
iptables -w -t mangle -D OUTPUT -d 1.1.1.1 -p udp --dport 53 -j MARK --set-mark 0x99
ip rule del pref 98 fwmark 0x99 lookup 1099
ip route flush table 1099
```

Ожидается: `nslookup` получает адрес, RX/TX-счётчики `xtun` растут. Если
DNS-порт 53 у VPS закрыт, взять другой UDP-эхо-приёмник и проверить
аналогично. Если UDP не проходит — **остановиться**, сохранить
`/tmp/enodia-meow.log`, `ip -s link show xtun`, вывод `nslookup`; не
включать meow по умолчанию и не переводить Hysteria2.

Дополнительно полезно проверить UDP ASSOCIATE напрямую (SOCKS5 CMD=3)
клиентом с ПК/скриптом; лабораторный QEMU-тест
`.github/workflows/meow-lab-test.yml` уже прошёл успешно: run
[50507766471](https://github.com/alexbaryshef-dot/enodia/actions/runs/50507766471),
реальный Xray VLESS Vision+TLS, TCP и UDP-эхо через ASSOCIATE. Подробности
— в `docs/meow-test-status.md`.

## 3. Память и скорость

```sh
mpid=$(cat /tmp/enodia-meow.pid)
awk '/VmRSS|VmHWM|Threads/{print}' /proc/$mpid/status
cat /proc/$(cat /tmp/enodia-hev.pid)/status | awk '/VmRSS|VmHWM/{print}'
```

Замер до/после одинаковой нагрузкой:

- Xray: `engine set xray; restart`, записать RSS xray и hev, прогнать
  iperf3 TCP/UDP через сервер;
- Meow: `engine set meow; restart`, те же замеры.

Если iperf3-сервера нет, заменить его на `curl` через SOCKS (несколько
параллельных загрузок) и UDP-тест из п. 2; в отчёте явно назвать метод.
Для 24-часового профиля памяти запускать сэмплер RSS/VmHWM раз в 5 минут
(через `start-stop-daemon -S -b` или cron) и сравнить с исходным Xray.

## 4. Сценарии этапа 6

1. **Fail-open:** при активном meow остановить hev (`start-stop-daemon -K -p
   /tmp/enodia-hev.pid` или `ip link del xtun`); убедиться, что default в
   table 1000 исчез, помеченный трафик идёт напрямую, затем watchdog
   восстанавливает несущую. Затем `transport.sh down xray` — порт 10808
   свободен, xtun отсутствует, `.transport` не меняется.
2. **Ребут:** `reboot`; после SSH-доступа проверить `.transport=xray`,
   `xtun`, meow на 10808, egress и DNS. Автозапуск идёт через heal →
   `transport.sh up xray` → выбранный движок.
3. **Смена транспорта:** `transport.sh switch awg --home`, затем обратно
   `switch xray --home`; проверить, что mark-core/iptables/ipset/ip rule не
   изменились, старые meow/hev погашены, table 1000 снова на xtun.
4. **Failover:** подготовить два VLESS-профиля; остановить текущий сервер
   (или заведомо нерабочий первый) и `transport.sh failover xray`; убедиться,
   что поднялся второй, `.xray-active` обновился, DNS/endpoint-bypass
   переиграны; при отказе всех — fail-open, не blackhole.
5. **Слоты:** включить доп-выход с транспортом Xray; ожидать отдельный
   meow на `10832`, `xtun2`, table 1002. Проверить `slot-up/slot-down/
   slot-health` и исчезновение слотового процесса на `down`.
6. **DNS:** при meow активном переключить DoH в панели и обратно; убедиться,
   что `/etc/dnsmasq.d` и upstream восстанавливаются, резолвинг работает.
7. **Полные Xray-профили:** при наличии профиля с routing/balancers
   `engine set xray; restart` — убедиться, что Xray-ветка не сломана;
   `meow-convert.sh check <profile>` должен вернуть ошибку.

## 5. Что уже проверено без роутера

- Сборка и QEMU-запуск сырого и UPX-бинаря: `meow -v`.
- Статические проверки синтаксиса и конвертация ссылки/подписки в
  Clash YAML: workflow `Meow integration static tests`.
- Лабораторный QEMU-тест против Xray VLESS Vision+TLS: TCP и SOCKS5 UDP
  ASSOCIATE прошли (run 50507766471, см. `docs/meow-test-status.md`).

Всё, что требует ядра 4.4, xtun/hev, iptables RD15, watchdog и реального
VLESS-сервера пользователя, остаётся непроверенным до SSH-сеанса.
