# RD15: восстановление прав CGI после постоянной установки

После переноса runtime-файлов из `git archive` на роутер у
`web/cgi-bin/data` и `web/cgi-bin/status` (а также у корневых
`clean.sh`, `packages.sh`, `status.sh`, `transport.sh`, `uninstall.sh`)
оказался режим `664` вместо прежнего `755`. Из-за этого ломались
«Обзор», «Компоненты», графики CPU/RAM и «Маршрутизация» — панель не
получала JSON от CGI.

Исправлено на роутере:

```sh
chmod 755 /data/usr/app/enodia/{clean.sh,packages.sh,status.sh,transport.sh,uninstall.sh}
chmod 755 /data/usr/app/enodia/web/cgi-bin/{data,status}
chmod 755 /data/usr/app/enodia/{transport-meow.sh,meow-convert.sh}
```

Проверка: `/cgi-bin/data` снова отвечает JSON (`403 need_login` без
сессии — штатное поведение), `transport.sh engine get` → `meow`,
`transport.sh ready xray` → 0. При следующих деплоях нужно сохранять
исполнительные биты или делать `chmod` после распаковки.

## Подписки: «нет бинаря» при живом meow

После удаления Xray `/cgi-bin/list` всё ещё проверял `bin_present xray`
только по файлу `xray`. Панель берёт оттуда `srvBin.xray` для строк
серверов и подписок, поэтому показывала «нет бинаря», хотя VLESS-серверы
обслуживал установленный meow. Исправлено (коммит `04dda7f`):

```text
xray) if .vless-engine=meow or (.vless-engine is auto and meow exists):
          require meow + hev
      else require xray + hev
```

`web/cgi-bin/list` обновлён на роутере и проверен `sh -n`; права файла
восстановлены `755`. После жёсткого обновления панели подписи
«нет бинаря» в строках подписок исчезают.

Чтобы это не повторилось при повторном развёртывании из ветки, в Git
зафиксированы исполнительные биты (`100755`) для `clean.sh`, `packages.sh`,
`status.sh`, `transport.sh`, `uninstall.sh` и
`web/cgi-bin/{data,status,list}`. `git archive` теперь сохраняет их
исполнимыми; `transport-meow.sh` и `meow-convert.sh` уже были `100755`.
