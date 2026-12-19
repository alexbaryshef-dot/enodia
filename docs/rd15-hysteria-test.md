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

Это **ручной тест**, а не интеграция переключателя hy2: `transport.sh` для
`hy2` по-прежнему выбирает `transport-hy2.sh`, которому нужен бинарь
`hysteria` (не установлен). Чтобы Hysteria-профили Furk выбирались в панели
через meow, нужен отдельный `hy2`-конвертер и плагин/ветка `transport.sh`
для hy2. В текущую ветку это ещё не добавлено.

