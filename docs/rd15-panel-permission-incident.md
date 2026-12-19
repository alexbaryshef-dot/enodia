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

