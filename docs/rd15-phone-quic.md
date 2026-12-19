# RD15: YouTube на телефоне — QUIC через meow

После увеличения лимита SOCKS до 1024 медленный запуск остался **только на
телефоне**; ПК и ТВ работали нормально.

## Наблюдения

- DHCP: `192.168.31.13` — OnePlus-13s (телефон с YouTube-трафиком),
  `192.168.31.207` — OnePlus-12, `192.168.31.12` — MIBOX4 (ТВ),
  `192.168.31.235` — ПК.
- У `.13` в conntrack есть потоки к Google `udp/443` с `[UNREPLIED]` и
  `bytes=0` в обратную сторону; TCP/443 при этом устанавливается и работает.
- У ТВ `.12` UDP/443-потоки к Google имеют ответные пакеты.
- `meow` после увеличения лимита не пишет `saturated at` — лимит соединений
  уже не причина.

Вывод: телефонный YouTube-клиент уходит в QUIC, а QUIC-потоки через
meow/VLESS не получают ответ и долго ждут перед fallback на TCP.

## Рабочее правило

Стандартное порт-правило Enodia (не изменение mark-core/общей маркировки):

```sh
sh /data/usr/app/enodia/apply-bypass.sh port-add 192.168.31.13 udp 443 block
```

Оно сохранено в `/data/usr/app/enodia-state/.port-rules`:

```text
192.168.31.13	udp	443	block
```

В ядре:

```text
-A VPN_PORTS -s 192.168.31.13/32 -p udp -m udp --dport 443 -j DROP
```

Так YouTube на этом телефоне сразу идёт по TCP/TLS, без ожидания QUIC.
Откат:

```sh
sh /data/usr/app/enodia/apply-bypass.sh port-del 192.168.31.13 udp 443
```

Изменение хранится в состоянии Enodia и переживает перезагрузку.

## Глобальное значение по умолчанию (20.12)

После подтверждения владельца, что на телефоне YouTube «летает», правило
для одного IP заменено общим правилом для всех устройств:

```sh
sh /data/usr/app/enodia/apply-bypass.sh port-del 192.168.31.13 udp 443
sh /data/usr/app/enodia/apply-bypass.sh port-add any udp 443 block
```

В состоянии Enodia теперь одна строка:

```text
any	udp	443	block
```

В таблице mangle:

```text
-A VPN_PORTS -p udp -m udp --dport 443 -j DROP
```

Это стандартное персистентное правило Enodia (не изменение `mark-core.sh` и
не глобальная маркировка); оно применяется ко всем LAN-клиентам и
переживает перезагрузку. Откат:

```sh
sh /data/usr/app/enodia/apply-bypass.sh port-del any udp 443
```

После перестройки conntrack meow кратковременно перезапустился; затем
`transport.sh health xray` → 0, egress через SOCKS снова работает.
