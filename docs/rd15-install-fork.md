# Установка форка Enodia с Meow

Форк: `alexbaryshef-dot/enodia`, ветка `feat/meow-transport`.
Отдельный установочный архив: **`enodia-setup-1.7.0-meow-100190.zip`**
(код пакета `100190`). Он собран из этой ветки и содержит:

Готовый релиз:
<https://github.com/alexbaryshef-dot/enodia/releases/tag/v1.7.0-meow-100190>
(ассеты `enodia-setup-1.7.0-meow-100190.zip` и `enodia-100190.tar.gz`).

- исправленный `meow` 0.32.0 для `arm64` и `armv7` (gRPC-патч, low-memory
  настройки запуска, `max-connections: 1024`, `tcp-idle-timeout: 300`) —
  мастер кладёт его вместе со стартовым набором `byedpi`/`nfqws`/`hev`,
  так что после установки он сразу есть на роутере;
- `meow-convert.sh`, `transport-meow.sh`, meow-режим в `transport-hy2.sh`
  (VLESS и Hysteria2 через meow, без бинаря `hysteria`);
- все изменения панели/скриптов ветки.

Это **неофициальная сборка форка**, не подписанная ключом upstream Enodia.
Автообновление через `gh-update.sh` с upstream-канала может заменить её
обычной Enodia — не запускайте его, пока не решите, как обновлять форк.
Встроенная самопроверка `enodia.py --check-archive` пройдена:
`[ OK ] 1.7.0 (100190): 150 files, 13 setup files, 54 binaries`.

## Установка «с нуля»

1. Скачайте `enodia-setup-1.7.0-meow-100190.zip` со страницы Releases форка
   (или возьмите из `artifacts/fork-release/` на компьютере, где он собран)
   и распакуйте целиком.
2. Windows: запустите `enodia-setup.bat`; macOS: `enodia-setup.command`;
   Linux: `./enodia-setup.sh`.
3. Пройдите мастер, как обычно: IP роутера, пароль, установка панели.
   Мастер сам загружает `meow` и `hev` (arm64/armv7) вместе со
   стартовым набором; отдельно устанавливать Meow из «Компонентов»
   не требуется. В «Компонентах» он должен отображаться установленным.
   Для Hysteria2/VLESS используется meow; бинарь `hysteria` не нужен.
4. Импортируйте подписку и выберите сервер. Для RD15 это профили Furk:
   VLESS через `Meow`, Hysteria через `Hysteria2` (движок meow выбирается
   автоматически).
5. Если нужен глобальный блок QUIC, как на RD15:

```sh
sh /data/usr/app/enodia/apply-bypass.sh port-add any udp 443 block
```

Пункты 4–5 — это настройки состояния, а не часть установочного архива:
подписка/токены и правила не кладутся в публичный пакет.

## Альтернатива: Download ZIP ветки

Можно также скачать исходники ветки
`feat/meow-transport` через **Code → Download ZIP** (в корне ветки лежат
новый `enodia-100190.tar.gz` и `release.txt`), распаковать и запустить
`enodia-setup.bat`/`.command`/`.sh` оттуда. Проверка архива также проходит.
Но для чистой установки надёжнее готовый setup ZIP из релиза.
