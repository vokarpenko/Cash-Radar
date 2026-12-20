# Настройка CashRadar

## Окружения

Облачный проект **Cash Radar** (`mawljmoijqhcdbmszglq`) использует PostgreSQL 17 и Supabase Auth. В репозитории находятся миграции схемы, Edge Functions и проверки. Перед облачной публикацией сверяйте применённые миграции командой из раздела «Миграции». Для сквозных тестов используйте локальный Supabase.

Локальный Supabase через Docker использует тестовые данные. Почта перехватывается Mailpit. Миграции настраивают RLS и приватное хранилище выписок.

Нужны Flutter 3.44.9 stable, Dart 3.12.2, Node.js и Supabase CLI 3 (`npx --yes supabase@3`), Docker Desktop, а также Chrome для Web, Android SDK и Xcode для мобильных сборок. Минимальная версия iOS проекта — 15.0. Точные версии Dart-зависимостей приложения — в `app/pubspec.lock`.

## Запуск локального Supabase

В Docker Desktop на macOS выберите **Settings → Resources → Network → Port binding behavior → Localhost by default**. Эта настройка влияет на публикацию портов других контейнеров по умолчанию. Ограничение только через сеть Docker на macOS может не защитить порты на хосте; после старта проверяйте их через `lsof`.

```sh
# Из корня репозитория; Docker Desktop должен быть запущен.
docker network inspect cash-radar-loopback >/dev/null 2>&1 || \
  docker network create -o com.docker.network.bridge.host_binding_ipv4=127.0.0.1 cash-radar-loopback
SUPABASE_EXPERIMENTAL_STACK=0 npx --yes supabase@3 start --network-id cash-radar-loopback
lsof -nP -iTCP:54321 -iTCP:54322 -iTCP:54323 -iTCP:54324 -iTCP:54327 -sTCP:LISTEN
python3 scripts/configure_local_supabase.py
```

На хосте должны отображаться только `127.0.0.1` и `::1`, не `*`. Скрипт создаёт игнорируемый файл `app/config/local-supabase.json` с локальным URL и публичным ключом, не перезаписывая существующий файл. Если локальные ключи изменились, обновите конфигурацию вручную. Локальный Studio — `http://127.0.0.1:54323`, перехваченные письма — `http://127.0.0.1:54324`. Обычная остановка сохраняет данные:

```sh
SUPABASE_EXPERIMENTAL_STACK=0 npx --yes supabase@3 stop
```

Не используйте `--no-backup` и `db reset`, если локальные данные нужно сохранить.

## Запуск приложения

Для локального тестирования:

```sh
cd app
flutter pub get
flutter run -d chrome --web-hostname localhost --web-port 3000 \
  --dart-define-from-file=config/local-supabase.json
```

Создайте тестовый аккаунт с адресом `example.test`, откройте письмо в Mailpit и перейдите по ссылке. Для проверки восстановления пароля запросите письмо через «Забыли пароль?». Подтверждение и восстановление используют PKCE: открывайте ссылку в том же браузере и на том же устройстве, где отправили запрос.

На Android запустите **CashRadar Local** с отдельным ID пакета и схемой ссылки для подтверждения:

```sh
# Из app; подставьте ID из adb devices.
adb -s emulator-5554 reverse tcp:54321 tcp:54321
ORG_GRADLE_PROJECT_cashRadarLocalTest=true flutter run -d emulator-5554 \
  --dart-define-from-file=config/local-supabase.json \
  --dart-define=CASHRADAR_ANDROID_LOCAL_TEST=true
```

Письмо для входа или восстановления нужно открыть через браузер на том же Android-устройстве. В локальном `supabase/config.toml` для этого разрешён `io.cashradar.localtest://auth-callback/**`. Изменения настроек Auth вступают в силу после остановки и повторного запуска локального Supabase.

Для облачного проекта в `app/config/local.json` укажите `https://mawljmoijqhcdbmszglq.supabase.co` и **publishable key** из Supabase Dashboard → Connect → API Keys. Файл исключён из Git. Для запуска с облаком используйте ту же команду Flutter, заменив `config/local-supabase.json` на `config/local.json`. Разрешённые URL возврата в облаке: `http://localhost:3000/**`, `http://127.0.0.1:3000/**`, `io.cashradar.app://auth-callback/**` и `https://cash-radar-3ta.pages.dev/**`. Локальная конфигурация Supabase отдельно задаёт локальные адреса.

## Копия своего production-аккаунта для локальной разработки

Скрипт `scripts/copy_account_to_local.py` читает один аккаунт из production и заменяет данные **отдельного локального аккаунта**. Production открывается в транзакции `REPEATABLE READ READ ONLY`; запись направлена только в локальный PostgreSQL на `127.0.0.1:54322`. Обратной синхронизации нет. При обновлении локальные изменения выбранного аккаунта заменяются, включая локальное состояние обработчика Gmail. Другие локальные аккаунты не заменяются; при нарушении связей транзакция отменяется.

1. Запустите локальный Supabase по инструкции выше и убедитесь, что локальные и production-миграции соответствуют текущему репозиторию. Если локальные миграции отстают, примените `npx --yes supabase@3 migration up --local` только после проверки; не используйте `db reset` для обновления копии.
2. Запустите приложение с `config/local-supabase.json`, создайте отдельный локальный аккаунт (например, с адресом `copy@example.test`) и подтвердите почту через локальный Mailpit. Придумайте отдельный локальный пароль. Production-пароль, сессии, ключи быстрого входа и учётные данные устройств не копируются.
3. Создайте окружение Python в корне репозитория и установите драйвер:

   ```sh
   python3 -m venv .venv
   .venv/bin/python -m pip install 'psycopg[binary]>=3.2,<4'
   ```

4. Возьмите PostgreSQL connection URI **production-проекта** в настройках подключения Supabase. Это не API URL и не publishable key. Лучше использовать роль PostgreSQL с правами только на чтение соответствующих таблиц, включая `auth.users` для поиска аккаунта и указанные в скрипте таблицы `private`. Если в пароле URI есть специальные символы, их нужно закодировать по правилам URL. Скрипт запрашивает URI скрытым вводом; не передавайте его аргументом командной строки и не добавляйте в Git. Проверка сертификата TLS обязательна. Для локального PostgreSQL по умолчанию используется стандартный пароль `postgres`; если он изменён, задайте `CASHRADAR_LOCAL_DB_PASSWORD` в окружении процесса.
5. Сначала выполните предпросмотр из корня репозитория, введите email production-аккаунта, email локального аккаунта и production PostgreSQL URI. Скрипт покажет только число строк по таблицам:

   ```sh
   .venv/bin/python scripts/copy_account_to_local.py
   ```

   Чтобы применить копию, запустите ту же команду с `--apply` и снова введите данные. Флаг **заменяет** данные выбранного локального аккаунта; при ошибке изменения откатываются одной транзакцией.

   ```sh
   .venv/bin/python scripts/copy_account_to_local.py --apply
   ```

Копируются счета, операции, категории, бюджеты, связи переводов, история импорта и уведомления. Идентификатор владельца и банковские справочники сопоставляются с локальными. Устройства уведомлений в копии отозваны, их токены заменены случайными значениями. Оригинальные файлы выписок в Supabase Storage, Gmail OAuth, фоновые задания и production-секреты не копируются: записи об импортах останутся видимыми, но открыть исходный файл локально не получится. Скрипт не сохраняет выгрузку на диск; сами финансовые данные остаются в локальной базе Docker. Копия актуальна на момент последнего запуска, а не обновляется автоматически. После копирования войдите в локальное приложение под локальным email и паролем.

Автотест на синтетическом локальном аккаунте: `RUN_LOCAL_COPY_TESTS=1 .venv/bin/python -m unittest discover -s scripts/tests -p test_copy_account_to_local.py`. Он создаёт и удаляет только собственные тестовые записи.

Облачный Supabase требует подтверждения email. Встроенная почта предназначена для тестирования: отправляет письма только участникам организации и ограничена двумя письмами в час. Для других адресов нужна настройка собственного SMTP; тариф и условия выбранного провайдера нужно проверить отдельно. Не отключайте подтверждение адреса ради обхода ограничения. [Документация Supabase](https://supabase.com/docs/guides/auth/auth-smtp).

Публичный ключ попадает в клиентскую сборку и не является секретом. Не помещайте в приложение `service_role`, secret key, токен доступа, пароль БД или другие секреты. Приложение принимает HTTP только для явно включённой локальной конфигурации и адресов localhost, 127.0.0.1 или Android emulator 10.0.2.2; для облака требуется HTTPS.

## Сборка для Cloudflare Pages

Проект Pages `cash-radar` подключён к GitHub `vokarpenko/Cash-Radar`, рабочая ветка — `main`, адрес — https://cash-radar-3ta.pages.dev. Корень проекта — корень Git-репозитория, команда сборки — `bash scripts/build_cloudflare_pages.sh`, каталог результата — `app/build/web`. Скрипт проверяет публичные переменные `SUPABASE_URL` и `SUPABASE_PUBLISHABLE_KEY`, устанавливает Flutter 3.44.9 с проверкой ревизии и собирает приложение. Обе переменные заданы в настройках сборки Pages; ключ попадёт в публичный JavaScript, поэтому использовать можно только publishable/anon key. Секреты и локальные конфигурационные файлы в Git не добавляются.

Отдельный Cloudflare Worker `cash-radar` для публикации приложения не используется; его Git-сборки отключены. Не путайте его с одноимённым Pages-проектом: сборки Pages остаются подключены к репозиторию.

Для прямых переходов и обновления защищённых страниц используется стандартный SPA fallback Cloudflare Pages; файл верхнего уровня `404.html` добавлять не следует. Регистрации и восстановлению пароля нужен адрес сайта в разрешённых Supabase Auth Redirect URLs. Если preview-сборки используют тот же облачный Supabase, это общее окружение с рабочими данными, а не изолированный тестовый backend; адрес каждой preview-сборки также требует отдельного разрешения для возврата из письма.

Новому пользователю создаются профиль и 20 категорий, включая две категории собственных переводов. В справочнике три банка. Локальные тесты проверяют изоляцию через API под разными аккаунтами. Счета можно архивировать и восстанавливать. Основная валюта выбирается в настройках. Раздел «Операции» поддерживает ручные доходы и расходы, редактирование, поиск и фильтры по всей истории. Суммы вводятся с точностью до двух знаков. Для операции в валюте, отличной от валюты счёта, укажите обе фактические суммы.

На Android и iOS используются защищённые средства хранения системы, а браузер хранит сессию через Supabase SDK в локальном хранилище сайта: это требует защиты приложения от XSS и HTTPS на опубликованном сайте. Пароль в приложении не сохраняется. Перед публикацией заменить примерные идентификаторы пакета `com.example.cash_radar` на принадлежащие проекту и перепроверить mobile deep links.

[Ручное развёртывание и проверки быстрого входа на Android](android_fast_login.md).

## Миграции

Типы счетов включают банковский счёт (`bank`) и банковскую карту (`card`); оба привязаны к банку. Миграция схемы сохраняет прежние типы и не переклассифицирует существующие записи. Тип можно изменить в форме счёта без удаления операций.

Для конкретных счетов со скриншота владельца подготовлен отдельный скрипт `scripts/classify_existing_accounts.sql`. Он принимает UUID владельца, сверяет точные названия, банк и валюту всех восьми счетов и при несовпадении ничего не меняет. Сначала запустите без `apply` и проверьте таблицу; `-v apply=true` применяет показанные типы. Скрипт следует выполнять только после миграции базы и обновления приложений: старые версии клиента не умеют отображать тип `card`. Укажите подключение к нужной базе в `DATABASE_URL` и UUID владельца в `owner_id`; перед выполнением убедитесь, что подключение указывает на нужное окружение.

```sh
psql "$DATABASE_URL" -v owner_id='UUID_ВЛАДЕЛЬЦА' -f scripts/classify_existing_accounts.sql
# Только после проверки результата:
psql "$DATABASE_URL" -v owner_id='UUID_ВЛАДЕЛЬЦА' -v apply=true -f scripts/classify_existing_accounts.sql
```

Новые миграции в запущенной локальной БД можно применить без сброса данных:

```sh
SUPABASE_EXPERIMENTAL_STACK=0 npx --yes supabase@3 migration up --local
```

Для облачной БД команды запускаются из корня репозитория:

```sh
npx --yes supabase@3 login
npx --yes supabase@3 link --project-ref mawljmoijqhcdbmszglq
npx --yes supabase@3 migration list --remote
npx --yes supabase@3 db push --dry-run --remote
npx --yes supabase@3 db push --remote
```

Перед подтверждением проверяйте целевой проект и точный список миграций. Удалённую БД не сбрасывать; применённые миграции не переписывать. Не передавайте токены или пароли в чат и не коммитьте их.

## Автоматическая публикация Supabase

Workflow `.github/workflows/supabase-deploy.yml` проверяет pull request в `main`. После push или merge в `main` он повторяет проверки, применяет миграции и публикует `import-statement`, `gmail-collector`, `exchange-rates`, `categorize-merchant` и `fast-login` в проект `mawljmoijqhcdbmszglq`. Для быстрого входа один раз настройте секреты и провайдер OIDC. Проверки включают Flutter, Deno и локальный Supabase. Android-сборка и тесты запускаются локально. Запуски деплоя выполняются последовательно. Перед записью workflow сверяет текущий commit ветки.

Однократная настройка владельцем репозитория:

1. Создать отдельный Supabase personal access token с доступом к проекту и операциям CLI и добавить его в GitHub → Settings → Secrets and variables → Actions → New repository secret под именем `SUPABASE_ACCESS_TOKEN`. Не использовать ключи API или Gemini вместо этого токена. Для scoped token CLI указывает `database_write`, `database_pooling_config_read`, `projects_read`, `branching_production_read`, `edge_functions_write` и `edge_functions_read` (часть прав зависит от способа подключения и конфигурации проекта).
2. Если подключение CLI к базе потребует пароль, добавить пароль БД как необязательный GitHub secret `SUPABASE_DB_PASSWORD`. Пароль и токен не сохраняются в репозитории.
3. Убедиться, что в Supabase Edge Function Secrets настроен `GEMINI_API_KEY`: workflow не хранит и не изменяет ключ Gemini. При ротации ключ меняется непосредственно в Supabase.
4. Убедиться, что отдельная опция Supabase GitHub Integration «Deploy to production» отключена, если используется этот workflow, чтобы два независимых механизма не применяли изменения одновременно.
5. Отправить ветку с workflow и влить в `main`. В GitHub → Actions → **Verify and deploy Supabase** отслеживать проверки и публикацию. Уже влитый commit не запускает новый workflow задним числом: после появления workflow в `main` его также можно запустить кнопкой **Run workflow** для ветки `main`.

Cloudflare Pages публикует фронтенд из `main` независимо от GitHub Actions. Возможна короткая разница между версиями приложения и базы или ситуация, когда frontend опубликован, а backend-проверка не прошла. Схему и код нужно менять с обратной совместимостью, а статусы проверять в обоих сервисах. `workflow_dispatch` из ветки, отличной от `main`, production не публикует. Миграции не откатываются автоматически при ошибке следующего шага; перед повторным запуском нужно проверить журнал и фактическое состояние Supabase.

## Проверки

```sh
cd app
flutter analyze
flutter test
flutter build web
# Только изолированный локальный Supabase; создаёт и удаляет тестовых пользователей и таблицу.
flutter test --dart-define-from-file=config/local-supabase.json \
  --dart-define=RUN_LOCAL_AUTH_TESTS=true test/local_auth_integration_test.dart
# Реальные таблицы и два локальных пользователя; фикстуры удаляются после теста.
flutter test --dart-define-from-file=config/local-supabase.json \
  --dart-define=RUN_LOCAL_FOUNDATION_TESTS=true test/local_foundation_integration_test.dart
# Операции и расчёт баланса двух локальных пользователей.
flutter test --dart-define-from-file=config/local-supabase.json \
  --dart-define=RUN_LOCAL_TRANSACTIONS_TESTS=true test/local_transactions_integration_test.dart
# Проверка доступности облачной БД с публичным ключом.
flutter test --dart-define-from-file=config/local.json \
  --dart-define=RUN_SUPABASE_INTEGRATION_TESTS=true test/connection_integration_test.dart
```

В обычный запуск `flutter test` входит проверка компактных экранов, горизонтальных окон и масштаба текста 200%. Для отдельного прогона используйте `flutter test test/responsive_layout_test.dart`. Интеграционные тесты с локальным Supabase включаются флагами выше. Они проверяют счета, операции, точность сумм, вычисление баланса, ограничения валют и изоляцию через API двух тестовых пользователей. Фикстуры удаляются после завершения.

Для SQL-проверок и конкурентных изменений категорий из корня репозитория:

```sh
docker exec -i supabase_db_Cash-Radar psql -U postgres -d postgres \
  -v ON_ERROR_STOP=1 < supabase/tests/foundation.sql
python3 supabase/tests/category_concurrency.py
```

SQL-тест откатывает свои фикстуры; конкурентный тест создаёт и удаляет только собственного тестового пользователя. Запускать их только на локальном Supabase.

## Локальная проверка импорта

Формат и пример файла описаны в [CashRadar CSV](cashradar_csv.md), особенности выписок — в [Райффайзенбанк CSV](raiffeisen_csv.md), [Сбербанк PDF](sber_pdf.md), [Ameria XLSX](ameria_xlsx.md), [ACBA XLSX](acba_xlsx.md) и в [разделе Альфа-Банка](gmail_collector.md). В отдельном терминале из корня репозитория запустите Edge Functions в той же сети, что и локальный Supabase. Для проверок без Gmail и Gemini явно передайте пустой файл переменных:

```sh
SUPABASE_EXPERIMENTAL_STACK=0 npx --yes supabase@3 functions serve \
  --network-id cash-radar-loopback --env-file /dev/null
```

Затем из корня репозитория выполните проверки. Сквозной тест использует только локальный адрес и временных пользователей; он удаляет только собственные тестовые объекты и аккаунты.

```sh
npx --yes deno@2 test --allow-read supabase/tests/*_test.ts
docker exec -i supabase_db_Cash-Radar psql -U postgres -d postgres \
  -v ON_ERROR_STOP=1 < supabase/tests/statement_imports.sql
docker exec -i supabase_db_Cash-Radar psql -U postgres -d postgres \
  -v ON_ERROR_STOP=1 < supabase/tests/deduplication.sql
docker exec -i supabase_db_Cash-Radar psql -U postgres -d postgres \
  -v ON_ERROR_STOP=1 < supabase/tests/categorization.sql
python3 supabase/tests/import_e2e.py
```

Для облачного развёртывания после проверки списка миграций и целевого проекта отдельно публикуется функция `npx --yes supabase@3 functions deploy import-statement --remote=mawljmoijqhcdbmszglq --use-api`. Проверка JWT остаётся включённой; `--no-verify-jwt` и `--prune` не использовать.

## AI-категоризация локально

Добавьте `GEMINI_API_KEY` в игнорируемый Git файл `supabase/functions/.env`. Не включайте его в клиентскую конфигурацию и не передавайте в чат. Локально запустите функцию `npx --yes supabase@3 functions serve categorize-merchant --network-id cash-radar-loopback`. Перед облачной публикацией необходимо отдельно добавить этот секрет в настройки Supabase и развернуть миграцию и функцию; до этого AI на опубликованном сайте недоступен. Не печатайте ключ в терминале и журналах.

```sh
npx --yes deno@2 test supabase/tests/ai_categorization_test.ts
docker exec -i supabase_db_Cash-Radar psql -U postgres -d postgres \
  -v ON_ERROR_STOP=1 < supabase/tests/ai_categorization.sql
docker exec -i supabase_db_Cash-Radar psql -U postgres -d postgres \
  -v ON_ERROR_STOP=1 < supabase/tests/ai_unrecognized.sql
docker exec -i supabase_db_Cash-Radar psql -U postgres -d postgres \
  -v ON_ERROR_STOP=1 < supabase/tests/ai_model_quotas.sql
docker exec -i supabase_db_Cash-Radar psql -U postgres -d postgres \
  -v ON_ERROR_STOP=1 < supabase/tests/delivery_category.sql
python3 supabase/tests/ai_e2e.py
```

Последняя проверка работает только с локальным Supabase и тестовым аккаунтом, но делает настоящий запрос к Gemini с вымышленным названием. Реальные выписки при этом не используются. Доступность модели и квота зависят от проекта Google AI Studio.

## Проверка внутренних переводов

Логика и ограничения этапа 14 описаны в [transfers.md](transfers.md). Следующие команды используют только локальный Supabase; SQL-тест откатывает свои фикстуры, а API и конкурентная проверка создают и удаляют собственных синтетических пользователей:

```sh
docker exec -i supabase_db_Cash-Radar psql -U postgres -d postgres \
  -v ON_ERROR_STOP=1 < supabase/tests/internal_transfers.sql
python3 supabase/tests/transfer_concurrency.py
python3 supabase/tests/transfer_api_e2e.py
```

### Подпись Android release

Release-сборка использует `app/android/key.properties` и указанный в нём keystore. Оба файла содержат секреты и исключены из Git. Сохраните резервные копии keystore и `key.properties` в защищённом месте: потеря ключа может помешать выпускать обновления установленного приложения. Не используйте debug-ключ для публикации. Для новой машины скопируйте оба файла, затем выполните обычную release-сборку.

Публичный отпечаток сертификата указан в `app/web/.well-known/assetlinks.json`. При смене сертификата подписи нужно обновить привязку домена, а также настройки passkey на стороне Supabase. При публикации через Google Play App Signing требуется отпечаток сертификата подписи Google Play, который может отличаться от upload key.

### Перевод армянских описаний операций

В «Настройки → Основные» можно включить перевод армянских фрагментов и выбрать английский или русский язык. Перевод выполняется через [MyMemory](https://mymemory.translated.net/). Список обрабатывается, пока экран открыт; исходное описание, латиница, кириллица и цифры сохраняются. Тот же механизм используется для предварительных уведомлений. Переводы хранятся отдельно для каждого пользователя и языка; исходные английские переводы сохраняются. Настройка языка и переключатель действуют на текущем устройстве. Оригиналы и финансовые данные операций не изменяются. При недоступности сервиса или исчерпании лимита остаётся оригинал; повторить можно кнопкой на экране. Текст запроса и перевода не выводится в журналы приложения.

В запросе к MyMemory используется контактный email `cash.radar.app@gmail.com`, согласованный владельцем приложения; его можно заменить переменной Edge Function `MYMEMORY_EMAIL`. API-ключ и платный аккаунт не нужны. MyMemory заявляет бесплатный лимит 50 000 символов в день при указании действующего email; доступность и общий учёт лимита зависят от провайдера и исходящего IP. MyMemory хранит отправленные сегменты согласно своим условиям: могут передаваться и имена, написанные армянским. Фразы передаются по отдельности, ограничение 500 байт на запрос соблюдается. После миграции необходимо опубликовать Edge Function `translate-armenian`.
