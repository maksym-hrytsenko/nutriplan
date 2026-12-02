# Схема даних

SQLite-файл `nutriplan.sqlite` у `context.storageDirectory` (у хабі — `Application Support/Modules/nutriplan/`). Версія схеми — `PRAGMA user_version` (`NutriStore.schemaVersion`, зараз 1). Таблиці повторюють модель бота ([BOT_SPEC.md §3](BOT_SPEC.md)); додані поля позначено **(дод.)**.

```
products 1—N recipe_ingredients N—1 recipes
recipes  1—N order_dishes       N—1 orders
orders   1—N order_shopping_items N—1 products
analyses (order_ids — список id замовлень)
```

## products

| поле | тип | опис |
| --- | --- | --- |
| id | INTEGER PK | |
| name_cz | TEXT | назва чеською, як у магазині |
| brand | TEXT? | |
| measure_domain | TEXT | `weight` (г) або `count` (шт) |
| package_size | REAL > 0 | пачка в базовій одиниці |
| avg_unit_weight_g | REAL? | лише `count`: вага 1 шт для аналізу |
| price_czk | REAL? | ціна пачки; `null` — невідома |
| calories/protein/fat/carbs_per_100 | REAL? | на 100 г |
| category | TEXT? | групування й фільтр |
| aliases | TEXT? **(дод.)** | інші назви через кому: пошук і зіставлення на пристрої |
| tesco_url | TEXT? **(дод.)** | пряме посилання на товар |
| archived | INTEGER **(дод.)** | 1 — прихований, але на нього посилаються рецепти/замовлення |
| updated_at | TEXT (ISO 8601) | |

## recipes, recipe_ingredients

`recipes`: `id`, `title`, `instructions`, `tags` **(дод.**, через кому**)**, `archived` **(дод.)**, `created_at`.

`recipe_ingredients`: `id`, `recipe_id` (каскадне видалення), `product_id?` (`SET NULL`), `ingredient_name_raw`, `quantity` (у базовій одиниці товару; без товару — орієнтовно), `unit_note?`, `position` **(дод.**, порядок рядків**)**. Редагування рецепта переписує його інгредієнти повністю.

## orders, order_dishes, order_shopping_items

- `orders`: `id`, `created_at`.
- `order_dishes`: `order_id`, `recipe_id`, `times_per_week > 0`, `UNIQUE(order_id, recipe_id)` — страва в замовленні один раз (§7.12).
- `order_shopping_items`: знімок на момент підтвердження — `quantity_needed`, `package_count`, `quantity_to_buy`, `unit_price_snapshot?`, `line_total_snapshot?`, `checked` **(дод.**, відмітка «куплено»**)**.

## analyses (дод.)

`id`, `created_at`, `order_ids` (`"3,5"`), `input_text` (агреговані дані, надіслані з промтом), `result_text` (відповідь дослівно), `source` (`claude` | `manual`), `model?`.

## Налаштування (`context.defaults`)

| ключ | тип | за замовчуванням |
| --- | --- | --- |
| `language` | `system`/`uk`/`ru`/`en` | `system` |
| `aiEnabled` | Bool | `true` (працює лише з ключем) |
| `claudeModel` | String | `claude-opus-5-5` |
| `reminderEnabled`, `reminderWeekday` (ISO, 1 = пн), `reminderHour` | Bool, Int, Int | `false`, 5, 18 |
| `tescoSearchTemplate` | String з `{query}` | порожньо = `nakup.itesco.cz` |
| `draftPlan` | JSON `[PlannedDish]` | чернетка тижня |
| `hideChecked` | Bool | `false` |

Ключ Claude API — лише Keychain (`com.mgricenko.nutriplan` / `anthropic-api-key`), не в копіях і не в налаштуваннях.

## Правила розрахунків

Тільки в `NutriPlanCore/PlanRules.swift`, не дублювати в екранах:

- **Консолідація** (§5.1): сума `quantity × times` за товаром; `package_count = max(1, ⌈needed / package_size − 1e-9⌉)` (допуск від похибки дробів); незіставлені інгредієнти пропускаються.
- **Підсумки** (§5.3, §7.7): сума відомих `line_total`, «N з M», `/7` на день, лише в межах одного замовлення.
- **Аналіз** (§5.4, §7.8): поточні дані товарів; грами = кількість (weight) або кількість × вага штуки (count); без ваги чи без будь-якого з чотирьох нутрієнтів — у `missingCount`. Днів = замовлень × 7.

## Формати обміну

- **CSV товарів** — колонки бота (`name_cz,brand,measure_domain,package_size,avg_unit_weight_g,price_czk,calories_per_100,protein_per_100,fat_per_100,carbs_per_100,category`) + необов'язкові `aliases,tesco_url`. Імпорт оновлює товар з тією самою назвою й брендом (без урахування регістру), інакше додає; рядки з помилками пропускаються з номерами. Приклади: `examples/products_seed.csv`, `examples/products_template.csv`.
- **Резервна копія `.nutriplan`** — JSON `{"format": "nutriplan-backup", "version": 1, "exported_at", "library": {products, recipes(з ingredients), orders(з dishes, items), analyses}}` з id. Відновлення замінює все й спершу зберігає поточні дані в `Backups/before-restore-*.nutriplan`. Несумісна зміна формату: +1 у `Backup.currentVersion`, старі файли мають читатися. Нові поля моделей додаються з типовим значенням у `init(from:)`.
- **Файл оновлення `.nutriplan`** (`LibraryUpdate`): рецепти й товари, які готує Claude з рецептів користувача й фото замовлень Tesco (процес — у [CLAUDE.md](../CLAUDE.md), розділ «Рецепти й товари через Claude»). Розширення те саме, що в копії, а розрізняє їх поле `format`. Нічого не замінює й не видаляє; перед застосуванням показує підсумок і зберігає поточні дані в `Backups/before-update-*.nutriplan`.

  ```json
  {
    "format": "nutriplan-update",
    "version": 1,
    "note": "Tesco, замовлення 5.12.2026",
    "products": [
      {"name_cz": "Vejce M", "brand": "Tesco", "measure_domain": "count", "package_size": 10,
       "avg_unit_weight_g": 55, "price_czk": 69.9, "category": "vejce", "aliases": "яйця"}
    ],
    "recipes": [
      {"title": "Омлет", "instructions": "1. Збити…", "tags": "сніданок",
       "ingredients": [
         {"name": "яйця", "quantity": 3, "unit_note": "шт",
          "product": {"name_cz": "Vejce M", "brand": "Tesco"}},
         {"name": "кріп", "quantity": 10, "unit_note": "г"}
       ]}
    ]
  }
  ```

  Правила злиття (`LibraryUpdate.applied(to:)`, тести `LibraryUpdateTests`):
  - **Товари** зіставляються за назвою й брендом без урахування регістру, діакритики й зайвих пробілів. В існуючого товару змінюються лише поля, наявні у файлі. `aliases` об'єднуються, архівний товар повертається. Новий товар без `package_size` пропускається.
  - **Рецепти** зіставляються за назвою (серед неархівних), інакше створюються. Інгредієнт з тією самою назвою отримує `product`, `quantity` і `unit_note` з файлу, інші інгредієнти додаються в кінець, ніщо не видаляється. `instructions` і `tags` заповнюються, лише якщо порожні.
  - **`product`** в інгредієнті посилається на товар із файлу чи застосунку за назвою й брендом. Без бренду підходить єдиний товар із такою назвою. Не знайдено — інгредієнт лишається без товару (лічильник «Без знайденого товару»). `quantity` задається в базовій одиниці товару (г чи шт).
  - Назва інгредієнта, прив'язаного до товару, додається до `aliases` товару: розпізнавання на пристрої навчається.
  - Несумісна зміна формату: +1 у `LibraryUpdate.currentVersion`.
