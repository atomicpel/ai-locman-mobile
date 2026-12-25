# ai-locman-mobile

Мобильный клиент для общения с Codex с телефона.

- Приложение ходит по WebSocket (`wss://`) в `codex app-server` на сервере
  и ведёт обычные сессии Codex: чат, стриминг ответа, карточки команд,
  подтверждение команд с телефона, список сессий, выбор рабочей папки.
- Серверная часть: `codex app-server --listen ws://127.0.0.1:4577
  --ws-auth capability-token --ws-token-file <токен>` за Caddy
  (см. `deploy/`). Для своего провайдера см. раздел ниже.

## Свой провайдер без входа в ChatGPT

Нужна модель, разрешающая Codex app-server и поддерживающая Responses API
со стримингом и вызовами инструментов. Один лишь Chat Completions не подходит.
В `run/provider.env` (права 0600, каталог 0700, вне Git) укажите:

```ini
LOCMAN_PROVIDER_URL=https://provider.example.com/v1
LOCMAN_MODEL=your-model-id
LOCMAN_PROVIDER_KEY=your-api-key
```

Для локального прокси допустим `http://127.0.0.1:8082/v1`.
Если ключами уже управляет локальный прокси и он не требует клиентского
ключа, пропустите `LOCMAN_PROVIDER_KEY`. Ключ провайдера не вводится на телефоне.
Установите `deploy/provider.conf` как drop-in для `ai-locman-codex.service`
в `/etc/systemd/system/ai-locman-codex.service.d/`, выполните daemon-reload
и перезапустите службу после завершения активных задач. Для отката уберите
только этот drop-in, повторите daemon-reload и перезапуск. Настройки остальных
клиентов Codex не меняются. Проверьте новым чатом: ответ на сообщение,
а не только список чатов, подтверждает доступ к модели.
- Сборка APK — GitHub Actions (`.github/workflows/build.yml`),
  по образцу репозитория atomicpel/locman.

## Экран подключения

URL сервера: `wss://chat.example.com` (замените на адрес вашего сервера)
Токен: содержимое файла токена на сервере (`ai-locman-mobile/run/ws.token`).
Рабочая папка по умолчанию: `/root`

## Устройство кода

- `lib/codex_client.dart`: WebSocket, JSON-RPC, методы app-server.
- `lib/connection_keeper.dart`: переподключение после обрыва.
- `lib/approvals.dart`, `lib/approval_sheet.dart`: подтверждения и вопросы Codex.
- `lib/chat_log.dart`: история и стриминг чата.
- `lib/main.dart`: экраны.

## Выпуск версии

1. Поднять `version` в `pubspec.yaml` (число после `+` тоже).
2. Влить изменения в `main` и отправить ветку `release/vX.Y.Z`.
3. Если сборка не запустилась сама (ветка совпадает с `main`), выполнить
   `gh workflow run build.yml --ref release/vX.Y.Z`.
4. Actions соберёт APK, подпишет его и создаст релиз `vX.Y.Z`.

Ключ подписи лежит в секретах `ANDROID_KEYSTORE_B64` и
`ANDROID_KEYSTORE_PASSWORD`. Храните его копию: с другим ключом обновление
не установится поверх старой версии.
