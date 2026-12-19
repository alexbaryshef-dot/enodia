# RD15: проверка Hysteria2 из подписки Furk через meow

В `/data/usr/app/enodia-state/hy2-configs/` уже лежат четыре профиля
`sub-furk-Hysteria*.yaml` (Hysteria2 native YAML: server/auth/tls/socks5).
Бинарь `hysteria` на роутере не установлен; проверялся именно
`meow` (features включают `hysteria2`).

## Как проверялось

Для каждого профиля временно создавался Clash YAML с `type: hysteria2`
(`server`, `port`, `password`, `sni`, `skip-cert-verify: false`, `udp: true`)
и `socks-port: 11808`; `meow -t` прошёл для всех четырёх. Затем отдельный
временный экземпляр meow слушал 127.0.0.1:11808, а адреса Hysteria-серверов
получали временный `OUTPUT ACCEPT` в mangle, чтобы тест не уходил сам в себя
через основной xtun. Основной транспорт не переключался.

## Результаты

| Профиль | Сервер | Egress IP | 10 МБ Cloudflare |
|---|---|---|---:|
| 🇵🇱 Польша Hysteria (`9c0b800d`) | cdn.flatknot.net:443 | 80.47.19.66 | 3,365 с / 2,97 МБ/с |
| 🇳🇱 Нидерланды Hysteria (`a4603a7c`) | cdn.pleasejuststop.net:443 | 92.119.164.4 | 3,251 с / 3,08 МБ/с |
| 🇸🇪 Швеция Hysteria (`e2ff01a2`) | cdn.zestycider.com:443 | 31.22.93.194 | 7,93/10 МБ за 40 с / 0,198 МБ/с |
| 🇫🇷 Франция Hysteria (`sub-furk-Hysteria`) | cdn.wittylake.com:443 | 91.134.41.142 | 4,381 с / 2,28 МБ/с |

Все четыре профиля проходят `meow -t`, TCP egress через Hysteria2 работает.
Швеция сейчас медленная (0,2 МБ/с), остальные — 2,3–3,1 МБ/с. После теста
временный meow остановлен, временные iptables-правила и файлы удалены;
основной транспорт `xray/meow` остался жив.

## Ограничение

Изначально это был ручной тест: `transport.sh` для `hy2` выбирал
`transport-hy2.sh`, которому нужен бинарь `hysteria`. Интеграция добавлена
ниже.

## Интеграция Hysteria2 через meow в панель (20.12)

Коммит `9556350`:

- `meow-convert.sh` получил режим `hy2 <native.yaml> <out.yaml> [port]`:
  читает native Hysteria2 (`server: host:port`, `auth`, `tls.sni/insecure`),
  пишет Clash YAML `type: hysteria2` с тем же listener-контрактом
  (`socks-port`, `max-connections: 1024`, `tcp-idle-timeout: 300`,
  `MATCH,proxy`). Неизвестные ключи профиля отвергаются.
- `transport-hy2.sh` выбирает движок **meow**, если установлен meow
  (`.hy2-engine` может закрепить `hysteria`); `spawn_hysteria` для meow
  конвертирует `hysteria.yaml`, проверяет `meow -t` и запускает meow на
  том же 127.0.0.1:10808 с тем же hev/xtun/table 1000. Для `HY2_ENGINE=meow`
  слоты явно отказывают (слот-слой hy2 ещё не переведён).
- `transport.sh` получил `hy2_engine()`; `transport_installed hy2` теперь
  проверяет meow при движке meow. `web/cgi-bin/data` и `web/cgi-bin/list`
  сообщают hy2 установленным при наличии meow; `status.sh` показывает
  форму бинаря meow.

Проверено на RD15 после деплоя:

- `transport.sh ready hy2` → 0; `transport.sh list` → `xray hy2`;
- выбран профиль 🇵🇱 Польша Hysteria (`sub-furk-Hysteria-9c0b800d`):
  `hysteria.yaml`/`.hy2-active` заполнены, `transport.sh switch hy2 --home`
  вернул 0;
- `/tmp/enodia-meow-hy2.yaml` содержит `type: hysteria2`,
  `socks-port: 10808`, `max-connections: 1024`, `tcp-idle-timeout: 300`;
  процесс `/data/usr/app/enodia-bin/meow -d /tmp/enodia-meow-hy2-home -f …`;
- egress через 127.0.0.1:10808 → **80.47.19.66** (Furk/Польша Hysteria),
  `transport.sh health hy2` → 0; nslookup через xtun-маршрут отвечает;
- транспорт переключён на hy2 (`.transport=hy2`).

Таким образом, Hysteria2-серверы Furk теперь выбираются в панели и
обслуживаются meow без бинаря `hysteria`. Слоты hy2 через meow и
полный набор сценариев этапа 6 (failover/смена/сутки) для hy2 не проверялись.
