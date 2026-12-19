# RD15: насыщение SOCKS-листенера meow (YouTube/QUIC)

После перехода на meow YouTube на телефоне стал грузить видео очень долго.
В `/tmp/enodia-meow.log`:

```text
WARN meow_listener::mixed: Mixed listener 'socks' saturated at 256 concurrent
connections; new clients will queue
```

239 таких предупреждений в 17:58 UTC (01:58 по времени роутера). Это лимит
одновременных соединений `socks-port`/mixed listener в meow (по умолчанию
256; задаётся верхнеуровневым `max-connections`).

При этом UDP/443 (QUIC/YouTube) в conntrack присутствовал и имел ответные
пакеты; проблема была не в отсутствии QUIC как таковом, а в общем лимите
SOCKS-соединений: новые TCP-подключения (и обслуживание UDP-ассоциаций)
ждали очередь.

## Исправление

`meow-convert.sh` теперь пишет в YAML для всех режимов (xray JSON, vless://,
subscription):

```yaml
max-connections: 1024
```

Обе шапки конвертера обновлены (коммит `478e81e`). На роутере конвертер
развёрнут, `meow -t` нового YAML прошёл (`Configuration test passed`),
транспорт перезапущен через `vpn-toggle.sh off/on`.

После перезапуска:

- `/tmp/enodia-meow.yaml` содержит `max-connections: 1024`;
- `saturated at` в новом логе — 0;
- через 10–20 с после старта установлено ~38 соединений, затем до ~90–140,
  но не 256;
- YouTube `https://www.youtube.com/` через SOCKS — HTTP 200 за ~1.47 с;
- активный профиль на момент теста — `sub-sbkgibt-Austria`, egress
  157.173.29.66; 10 МБ Cloudflare через SOCKS — ~0.75 МБ/с (скорость
  сервера/канала переменная; это уже не лимит слушателя).

Если видео всё ещё медленно, следующий шаг — сравнить другой профиль
(например, ранее активный Poland) или отдельно проверить QUIC/сервер; лимит
256 устранён.

