# Локальный патч meow 0.32.0: gRPC write retry после Pending

## Симптом

На активном профиле RD15 (VLESS + gRPC + REALITY) непатченный meow 0.32.0
проходил REALITY handshake, но затем рвал соединение:

```text
Socks5 api.ipify.org:443 relay error (InvalidInput):
proxy-to-client: grpc: write buffer changed after Pending;
AsyncWrite requires retrying with the same buffer (up=0 down=0)
```

`curl` получал exit 35, 0 байт. Ошибка в
`crates/meow-transport/src/grpc.rs::GunStream::poll_write`.

## Причина и патч

После возврата `Poll::Pending` вызывающий relay-код повторял запись с
переразбитым/изменённым буфером. Строгий guard считал это нарушением
`AsyncWrite` и возвращал `InvalidInput`, хотя **ни один байт старого кадра
ещё не был передан в h2** — `pending_write` остаётся заполненным только до
получения capacity от `poll_capacity`.

Патч `patches/meow-grpc-reslice.patch` в этом случае:

1. перекодирует актуальный `buf` в новый gRPC-кадр;
2. вызывает `send.reserve_capacity(encoded.len())` для нового размера;
3. ждёт capacity и отправляет уже новый кадр.

Это делает `GunStream` устойчивым к переразбиению буфера, не меняя
остальной протокол и не отправляя устаревший кадр. Workflow
`.github/workflows/meow-build.yml` применяет патч к закреплённому
`v0.32.0` перед сборкой обеих архитектур (`aarch64` и `armv7`).

Патч — **локальный downstream workaround**. После обновления meow его нужно
перепроверить: в истории `grpc.rs` main после v0.32.0 исправления не было.

## Проверка

- Run [50510017480](https://github.com/alexbaryshef-dot/enodia/actions/runs/50510017480)
  — обе сборки success; `armv7` UPX 3 795 804 байта, SHA-256
  `5b3b8c2b77315427611b94f6b1999ebeb77aafb0dfa20e1af1b48fd1f5f3f081`.
- Патченый ARMv7-бинарь на RD15: `meow -t` активного gRPC+REALITY
  профиля — `Configuration test passed`.
- Через SOCKS5 127.0.0.1:10808: `https://api.ipify.org` вернул
  ожидаемый egress, 10 МБ Cloudflare — `HTTP 200`, 2.408 с,
  4 152 675 Б/с.
- hev/xtun: `nslookup example.com 1.1.1.1` через временную метку —
  ответ получен; в debug-логе meow виден
  `SOCKS5 UDP ASSOCIATE` → `UDP 127.0.0.1:... --> 1.1.1.1:53` →
  `VLESS UDP connecting to 1.1.1.1:53 via pl114.homelab-cdn.cloud:8443`.
  TCP через тот же xtun также прошёл.
- После проверки тестовые процессы остановлены, временные правила/файлы
  удалены; VPN возвращён в состояние **ON**, в котором он был на момент
  повторного входа на роутер.

