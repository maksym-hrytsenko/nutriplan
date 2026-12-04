# Архітектура

NutriPlan — Swift-пакет, що працює і як модуль хабу [Pocket](https://github.com/maksym-hrytsenko/pocket), і як окремий застосунок (`Standalone/`). Обидва показують той самий `NutriPlanRootView`.

```
pocket-kit (контракт)          ┌──────────── NutriPlan (UI, точка входу) ────────────┐
   HubModule, ModuleContext ──▶│ NutriPlanModule  AppModel  Views/*  Providers        │
   ModuleNotifier              │   Reminders      DebugLaunch                          │
                               └───────┬──────────────────────────┬───────────────────┘
                                       ▼                          ▼
                      NutriPlanStorage (SQLite, копії)   NutriPlanCore (без UI і сховища)
                       NutriStore, BackupManager,          Models, PlanRules, Formatting,
                       SQLiteDatabase                      Exchange (CSV, Backup, текст списку),
                                                           AI (промти, ClaudeAPI, розбір),
                                                           OnDeviceParsing, Localization
```

## Таргети

| Таргет | Що в ньому | Залежності |
| --- | --- | --- |
| `NutriPlanCore` | Модель, правила розрахунків, формати, промти (`Resources/Prompts/*.md`), побудова/розбір запитів Claude, розбір тексту рецепта, щоденник (`Diary/`: нутрієнти, база USDA, норми, індекс, запити ШІ для їжі, Open Food Facts), тексти uk/ru/en | Foundation, CryptoKit |
| `NutriPlanStorage` | `NutriStore` (схема, міграції, CRUD, архівування, імпорт, заміна з копії), `BackupManager` | Core, SQLite3 |
| `NutriPlan` | Екрани, `AppModel`, провайдери (`ClaudeClient`, `OnDeviceRecipeRecognizer` на Vision, `BundledKey` — ключ, вбудований зі `.env`), нагадування, `NutriPlanModule` | Core, Storage, PocketKit, SwiftUI/UIKit/Vision |

Сторонніх пакетів немає. Тести: `NutriPlanCoreTests`, `NutriPlanStorageTests` (Swift Testing, симулятор iOS).

## Стан і навігація

- `AppModel` (`@Observable`, один на `ModuleContext` через `NutriPlanRuntime`) тримає `Library` — весь вміст бази в пам'яті (сотні товарів); кожен запис іде через `write { store in … }`, після чого бібліотека перечитується.
- П'ять вкладок: **Харчування** (щоденник, перша), Тиждень, Рецепти, Товари, Історія. У кожної свій `NavigationStack` з шляхом `[Route]` у моделі: так маршрути зі сповіщень відкривають потрібний екран. Оцінка замовлень (Q/S/R/F) відкривається з «Харчування».
- Щоденник має власну модель `DiaryModel` (`AppModel.diary`): записи не входять у `Library` (їх стає багато), а читаються з SQLite за днями. Розрахунки — у `NutriPlanCore/Diary/DiaryRules.swift`. Деталі — [NUTRITION.md](NUTRITION.md).
- Маршрути (`onOpenRoute`, `pockethub://nutriplan/<route>`, `nutriplan://nutriplan/<route>`): `diary`, `diary/details`, `diary/trends`, `diary/settings`, `diary/add`, `plan`, `recipes`, `recipe/<id>`, `recognition`, `products`, `product/<id>`, `history`, `order/<id>`, `analysis`, `analysis/<id>`, `settings`.

## Провайдери (зовнішні сервіси)

| Інтерфейс | Реалізації | Без сервісу |
| --- | --- | --- |
| `RecipeRecognizer` | `ClaudeRecipeRecognizer` (vision + каталог у промті), `OnDeviceRecipeRecognizer` (Vision OCR + `RecipeTextParser` + `IngredientMatcher`) | на пристрої або вручну |
| `DietRater` | `ClaudeDietRater` (2 спроби, перевірка шаблону) | копіювання запиту в застосунок Claude і вставка відповіді |
| `TescoLinks` | посилання товару або шаблон пошуку | працює завжди (відкриває сайт) |
| `FoodEstimator` | `ClaudeFoodEstimator` (Haiku 5.5, за потреби основна модель; structured output), `MockFoodEstimator` (тестовий режим) | розбір тексту на пристрої (`FoodTextParser`), база, штрихкод, ручний ввід |
| Open Food Facts | `OpenFoodFactsClient` (одна відповідь на штрихкод, кеш у `ai_cache`) | ваші товари зі штрихкодом, ручний ввід |

Claude API: `POST /v1/messages`, `anthropic-version: 2026-10-21`, без `temperature/top_p/top_k`, `fallbacks: "default"` (бета `server-side-fallback-2026-07-01`), модель із налаштувань (`claude-opus-5-5` за замовчуванням), фото стискається до 1568 px JPEG. Відповіді оцінки зберігаються в `analyses`. Під час розробки реальні виклики заборонені: тести перевіряють лише запити й розбір.

## Хаб Pocket

- `pocket-module.json`: `id: nutriplan`, `product: NutriPlan`, `entry: NutriPlanModule`, дозволи `notifications`, `camera`, тип документа `.nutriplan`, іконка з `Media.xcassets`.
- `presentation: .fullScreen` (свої вкладки) з кнопкою «До Pocket» (`context.exitToHub()`).
- Налаштування маніфесту (мова, модель, нагадування, шаблон Tesco) хаб малює сам; ті самі ключі використовує власний екран налаштувань (там ще дані й копії). Ключа API й вимикача ШІ в налаштуваннях немає: ключ вбудовано під час збірки.
- `didLaunch`: `onRefresh` (щоденна копія, планування нагадувань), `onOpenRoute`, `onOpenFile` (файл оновлення від Claude — злиття після підтвердження; інший `.nutriplan` — відновлення з копії; CSV — імпорт).
- Сповіщення тільки через `context.notifier` (назву, іконку, групу й посилання додає хаб): `weekly-plan` (повторюване, маршрут `plan`), `order-photo` (разове, наступного дня о 19:00 після замовлення з інгредієнтами без товару, маршрут `order/<id>`), `water` (разове, якщо ввімкнено: наступна перевірка о 11/14/17/20 год, коли напоїв менше за темп дня, маршрут `diary`) і `result-*` (готовий результат у фоні). Бюджет — 1 постійне + разові.

## Окремий застосунок

`Standalone/project.yml` (XcodeGen) → `NutriPlanApp`: створює `ModuleContext` так само, як хаб (свій `UserDefaults`-набір `pocket.module.nutriplan`, тека `Application Support/Modules/nutriplan`), маршрутизує тапи сповіщень, `nutriplan://` і відкриті файли. Особисті значення (Team ID, префікс bundle id) — з `../Pocket/Config/Local.xcconfig` або `Standalone/Config/Local.xcconfig`.

Дані окремого застосунку й модуля в хабі різні (різні контейнери): переносяться через резервну копію.
