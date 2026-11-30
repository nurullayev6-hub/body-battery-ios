# TestFlight через аккаунт друга

Приложение собирает и отправляет в TestFlight GitHub Actions. Mac для этого не нужен: от друга нужен только платный аккаунт Apple Developer и 15 минут в браузере. Хасан ставит «Резерв» из приложения TestFlight, обновления приходят сами.

## Что делает друг (один раз, всё в браузере)

1. **Team ID.** [developer.apple.com/account](https://developer.apple.com/account) → Membership details → скопировать **Team ID** (10 символов).
2. **App ID с HealthKit.** developer.apple.com → Certificates, IDs & Profiles → Identifiers → «+» → App IDs → App.
   - Description: `Rezerv`
   - Bundle ID: **Explicit**, например `com.<ник_друга>.rezerv`
   - В Capabilities отметить **HealthKit** (галочку Background Delivery внутри HealthKit, если есть, тоже) → Continue → Register.
3. **Приложение в App Store Connect.** [appstoreconnect.apple.com](https://appstoreconnect.apple.com) → Apps → «+» → New App:
   - Platform iOS, Name `Rezerv Hasan` (имя должно быть уникальным во всём App Store, «Резерв» скорее всего занято; тестировщик видит его только в TestFlight)
   - Primary language Russian, Bundle ID из шага 2, SKU `rezerv`, User Access Full Access.
4. **Ключ API.** App Store Connect → Users and Access → Integrations → App Store Connect API → (если просит, Request Access) → «+»:
   - Name `GitHub Rezerv`, Access **Admin** (без Admin нельзя создавать сертификаты подписи)
   - Скачать `AuthKey_XXXXXXXXXX.p8` (скачать можно только один раз), записать **Key ID** и **Issuer ID** (вверху страницы).
5. **Пригласить Хасана в команду.** Users and Access → «+» → имя и Apple ID (почта) Хасана, роль **Developer** (или Marketing), доступ к приложению Rezerv → Invite. Хасан принимает приглашение из письма.
6. **Передать Хасану 5 значений** (лучше лично или в мессенджере с исчезающими сообщениями, файл `.p8` даёт полный доступ к аккаунту):
   Team ID, Bundle ID, Key ID, Issuer ID и сам файл `.p8`.

Если в аккаунте друга не приняты соглашения (Business → Agreements), App Store Connect попросит их принять: нужно только бесплатное соглашение, платное не нужно.

## Что делает Хасан

1. **Секреты в GitHub.** Репозиторий → Settings → Secrets and variables → Actions → New repository secret:
   - `APPLE_TEAM_ID` — Team ID
   - `BUNDLE_ID` — Bundle ID
   - `ASC_KEY_ID` — Key ID
   - `ASC_ISSUER_ID` — Issuer ID
   - `ASC_KEY_P8` — открыть `.p8` в Блокноте и вставить весь текст вместе со строками BEGIN и END
2. **Первая сборка.** Actions → TestFlight → Run workflow. Через 20–40 минут сборка появится в App Store Connect → Rezerv → TestFlight (ещё 5–15 минут на обработку у Apple).
3. **Тестировщик.** Друг (или Хасан, если у роли есть доступ): TestFlight → Internal Testing → «+» группа `Я` → добавить Хасана → включить **Automatic Distribution**, чтобы новые сборки приходили сами.
4. **iPhone.** Поставить **TestFlight** из App Store, войти тем же Apple ID, открыть приглашение → Install. Открыть «Резерв» → «Подключить Здоровье» → разрешить всё.
5. Старую версию из Sideloadly лучше удалить до установки из TestFlight.

## Как это работает потом

- Каждое изменение в ветке `main` само собирается и уходит в TestFlight, на телефоне просто жмёте «Обновить».
- Одна сборка в TestFlight работает 90 дней. Если долго не было изменений: Actions → TestFlight → Run workflow.
- На каждую сборку создаётся временный сертификат и в конце отзывается. Друг может получать письма Apple «certificate revoked/issued», это нормально.
- Внутреннее тестирование не требует проверки Apple. Внешнее (по публичной ссылке) потребовало бы проверку и политику конфиденциальности, нам оно не нужно.

## Если сборка упала

| Ошибка в логе | Что сделать |
|---|---|
| `Секреты TestFlight не заданы` | Не добавлены секреты или опечатка в имени `ASC_KEY_P8` |
| `Could not find App ... with bundle identifier` | Нет приложения в App Store Connect (шаг 3) или другой Bundle ID в секрете |
| `maximum number of certificates` | Друг удаляет лишние Apple Distribution в Certificates и перезапускает |
| `HealthKit` / `entitlement` в профиле | В App ID не включён HealthKit (шаг 2) |
| `Unauthorized` / `401` | Неверные Key ID, Issuer ID или текст `.p8`; ключ должен быть Admin |
| `SDK version` / `Xcode 26` | Apple подняла требования к Xcode; написать в проект, обновим |
