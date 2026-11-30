# Резерв Облако: данные Резерва в Claude

Резерв сам отправляет данные Apple Health и всё, что посчитал на телефоне, на **ваш собственный** бесплатный сервер Cloudflare. Claude читает их через коннектор и может разбирать готовность, сон, HRV, нагрузку, тренировки и прогнозы. Платные сервисы не нужны.

```
iPhone (Резерв) ──HTTPS, ключ──▶ Cloudflare Worker + база D1 ◀──MCP── Claude
```

## Что вы делаете один раз (≈15 минут, всё в браузере)

1. **Аккаунт Cloudflare.** Зарегистрируйтесь на [dash.cloudflare.com/sign-up](https://dash.cloudflare.com/sign-up) (бесплатно, карта не нужна). В меню слева откройте **Workers & Pages** хотя бы один раз: Cloudflare выдаст вам адрес вида `имя.workers.dev`.
2. **Account ID.** На той же странице Workers & Pages справа есть **Account ID**. Скопируйте.
3. **API-токен.** Справа вверху иконка профиля → **My Profile → API Tokens → Create Token** → шаблон **Edit Cloudflare Workers** → **Use template**. Ниже нажмите **+ Add more** и добавьте строку **Account · D1 · Edit**. В Account Resources выберите свой аккаунт → **Continue to summary → Create Token**. Скопируйте токен (показывается один раз).
4. **Ключ в Резерве.** На iPhone: Резерв → Настройки → **Резерв Облако** → **Создать**. Ключ скопируется.
5. **Секреты на GitHub.** Репозиторий `body-battery-ios` → **Settings → Secrets and variables → Actions → New repository secret**, три штуки:
   - `CLOUDFLARE_API_TOKEN` — токен из шага 3
   - `CLOUDFLARE_ACCOUNT_ID` — Account ID из шага 2
   - `REZERV_TOKEN` — ключ из шага 4
6. **Развернуть сервер.** Вкладка **Actions → Rezerv Cloud → Run workflow**. Через минуту откройте запуск: в итогах (Summary) будет **адрес сервера** `https://rezerv-cloud.….workers.dev`.
7. **Подключить телефон.** Резерв → Настройки → Резерв Облако: вставьте адрес → **Сохранить и отправить сейчас**. Потом один раз **Отправить подробную историю за 90 дней** (несколько минут).
8. **Подключить Claude.** В Резерве нажмите **Копировать адрес для Claude**. На [claude.ai](https://claude.ai) → **Настройки → Коннекторы → Добавить свой коннектор** (Add custom connector): имя `Резерв`, URL — вставить → **Добавить**. В чате включите коннектор «Резерв» в меню инструментов.

Готово. Спросите Claude, например: «Как я восстановился сегодня?», «Сравни сон за две последние недели», «Как нагрузка влияет на мой HRV на следующий день?».

## Как работает дальше

- Резерв отправляет данные сам: при открытии и в фоне, не чаще раза в 15 минут. Раз в 12 часов уходит вся история (90 дней здоровья, 180 дней нагрузки), в остальное время — последние 10 дней.
- Бесплатного тарифа хватает с большим запасом: приложение делает десятки запросов в день, лимит Cloudflare — 100 000.
- Код сервера: папка `cloud/`. При изменениях в ней GitHub сам прогоняет тесты и обновляет сервер.

## Безопасность

- Ключ — это пароль к вашим данным. Адрес коннектора содержит ключ, поэтому никому его не показывайте.
- Ключ хранится в Связке ключей iPhone и в секретах GitHub (их не видно даже в открытом репозитории).
- Данные лежат в вашей базе Cloudflare D1, доступ к ней есть только у вас.
- Если ключ утёк: Резерв → Настройки → **Новый ключ**, обновите секрет `REZERV_TOKEN`, снова запустите **Rezerv Cloud** и заново добавьте коннектор в Claude.

## Что видит Claude (инструменты коннектора)

| Инструмент | Что отдаёт |
|---|---|
| `rezerv_today` | готовность 0–100 с разбором и советом, отклонения от нормы, резерв энергии, CTL/ATL/TSB, ACWR, тренды, профиль, давность синхронизации |
| `rezerv_daily_metrics` | по дням: пульс покоя, HRV, сон, дыхание, SpO2, шаги, нагрузка, CTL/ATL/TSB, готовность, резерв, стресс |
| `rezerv_sleep` | ночи: фазы, эффективность, HRV и пульс во сне, оценка, гипнограмма |
| `rezerv_workouts`, `rezerv_workout` | тренировки: темп, пульс, зоны, TRIMP, hrTSS, отрезки, VO2max, поминутные ряды |
| `rezerv_training_load` | ряд нагрузки и формы, недели, виды спорта, распределение интенсивности |
| `rezerv_trend` | статистика метрики: средние, личная норма, отклонение, наклон |
| `rezerv_compare_periods` | сравнение двух периодов |
| `rezerv_correlate` | связь двух метрик с задержкой (например, нагрузка → HRV завтра) |
| `rezerv_day_detail` | 5-минутные ряды пульса, шагов, резерва и стресса за день |
| `rezerv_performance` | VO2max, прогнозы на 5 км – марафон, лучшая пробежка, аэробная эффективность |
| `rezerv_data_coverage` | какие даты есть в облаке |
| `rezerv_notes`, `rezerv_note_save`, `rezerv_note_delete` | заметки: цели, предпочтения, договорённости |

## Формат данных (`rezerv-sync-1`)

`POST /v1/ingest` с заголовком `Authorization: Bearer <ключ>`. Все поля необязательны, сервер дополняет записи (`json_patch`):

- `timezone`, `generated`, `profile` (age, weightKg, restingHR, maxHR, thresholdHR, hrvBaselineMs), `status` (readiness, load, intensity, weeks, sports, trends, alerts, sleepHabits, performance, reserveNow);
- `days[]` — `date` и rhr, hrv, sleepMin, sleepOnsetMin, resp, spo2, steps, load, trimp, ctl, atl, tsb, readiness, reserve{…}, stressAvg, sleep{…};
- `workouts[]` — id, start, sport, type, durationMin, distanceKm, avgHR, maxHR, kcal, trimp, hrTSS, zones3Min, zones5Min, pace, splits, vo2maxEstimate…;
- `streams[]` — id, hr[], speedMps[], cadence[] по минутам;
- `details[]` — день целиком в формате `rezerv-export-1` (см. `export-format.md`).
