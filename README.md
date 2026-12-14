# ai-locman-mobile

Мобильный клиент для общения с Codex с телефона.

- Приложение ходит по WebSocket (`wss://`) в `codex app-server` на сервере
  и ведёт обычные сессии Codex: чат, стриминг ответа, карточки команд,
  подтверждение команд с телефона, список сессий, выбор рабочей папки.
- Серверная часть: `codex app-server --listen ws://127.0.0.1:4577
  --ws-auth capability-token --ws-token-file <токен>` за Caddy
  (см. `deploy/`). На сервере нужен один раз выполненный `codex login`.
- Сборка APK — GitHub Actions (`.github/workflows/build.yml`),
  по образцу репозитория atomicpel/locman.

## Экран подключения

URL сервера: `wss://chat.example.com` (замените на адрес вашего сервера)
Токен: содержимое файла токена на сервере (`ai-locman-mobile/run/ws.token`).
Рабочая папка по умолчанию: `/root`
