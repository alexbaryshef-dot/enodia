# RD15: безопасный повтор интегрированного теста (этап 6)

> **20.12 01:04 staged-прогон выполнен успешно** после исправления
> `APPLY_BYPASS` в `transport-meow.sh`. Результат — в
> `docs/rd15-live-test-report.md`. Пункты ниже остаются планом для полного
> этапа 6 (ребут, слоты, failover, сутки) и постоянной установки.

Предыдущая попытка staged-интеграции закончилась незапланированным ребутом
роутера (см. `docs/rd15-live-test-report.md`). До повтора нужно:

1. Получить явное разрешение владельца на ещё одно переключение несущей.
2. Проверить текущее состояние: `vpn-toggle.sh`/`.vpn-off`, `.transport`,
   `.xray-active`, наличие Xray/XTUN. Снять заново baseline скорости/RSS.
3. Сохранить локально не только `enodia-state`, но и весь
   `/data/usr/app/enodia` (скрипты), а также список `bin`.
4. **Не запускать весь `vpn-toggle.sh on` вслепую.** Идти маленькими шагами,
   а прогресс писать в персистентный файл (не в `/tmp`, который исчезает
   при ребуте):

   ```sh
   TR=/data/usr/app/enodia-state/.stage6-trace
   echo "$(date '+%F %T') step=..." >> "$TR"; sync
   ```

   Перед каждым шагом фиксировать в trace `ps`, `ip route show table 1000`,
   `netstat -ltnp | grep 10808`, `ip link show xtun`, хвост
   `/tmp/enodia-meow.log`; после — то же самое.
5. Сначала проверить только чтение и конвертацию:
   `transport.sh engine get`, `transport.sh ready xray`,
   `transport-meow.sh status` (с окружением stage).
6. Только после этого — staged `transport-meow.sh up` при снятом `.vpn-off`
   (или staged `vpn-toggle.sh on`), но с уже включённым trace. При первом же
   несоответствии (нет 10808, нет xtun, нет default в table 1000, curl без
   egress) — остановиться, `transport-meow.sh down`, вернуть штатный Xray
   через настоящий `vpn-toggle.sh on`.
7. Если ребут повторится: после загрузки проверить `/sys/fs/pstore` (может
   быть пуст), `/tmp/messages` (новый `/tmp` содержит только текущую
   загрузку), а также сохранённый trace. Не повторять попытку до анализа.

Важно: `/tmp/enodia-stage*` при ребуте исчезает; `/tmp/messages` после
загрузки уже не содержит логов предыдущей загрузки. Первый staged-прогон
поэтому не оставил причины ребута. Наличие `reset_reason : HLOS Panic [0x47]`
в логе с меткой 23:21:45 (до ребута около 00:37) не доказывает связь.

После успешного `up` обязательны:

- `curl --socks5-hostname 127.0.0.1:10808 https://api.ipify.org`;
- `ip route show table 1000` → `default dev xtun`;
- `ip -s link show xtun` — счётчики растут;
- `nslookup example.com 1.1.1.1` через policy-routing Enodia;
- `transport-meow.sh status`, `transport.sh health xray`;
- `transport-meow.sh down` и проверка прямого DNS/fail-open;
- только потом — ребут, слоты, failover, суточный RSS.

Постоянная установка потребует места в `/data`: свободно ~2,6 МБ, UPX
meow armv7 ~3,8 МБ; отдельно решается удаление `xray.sqfs`/освобождение
места.
