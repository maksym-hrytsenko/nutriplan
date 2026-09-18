# NutriPlan

Реалізація описана в [docs/SPEC.md](docs/SPEC.md), контекст для розробки — у [CLAUDE.md](CLAUDE.md).

## Встановлення

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
```

Заповнити `.env`:
- `BOT_TOKEN` — токен від @BotFather
- `OWNER_TELEGRAM_ID` — ваш Telegram user id (бот відповідає лише йому)
- `ANTHROPIC_API_KEY` — ключ для розпізнавання рецептів з фото і оцінки раціону

## Каталог товарів

У v1 каталог наповнюється напряму в БД (не через бота, докладніше — [docs/SPEC.md](docs/SPEC.md) §2).
Для старту є приклад каталогу `data/products_seed.csv` (20 типових позицій Tesco.cz) — свій каталог
формуйте за тим самим форматом і імпортуйте так само.

```bash
python -m scripts.import_products data/products_seed.csv
```

Скрипт лише додає рядки — повторний запуск того самого файлу задублює товари.

Опційно — кілька тестових рецептів (без фото/LLM), щоб одразу перевірити флоу "Нове замовлення":

```bash
python -m scripts.seed_sample_recipes
```

## Запуск бота

```bash
python -m src.main
```

## Тести

```bash
pip install -r requirements-dev.txt
pytest
```
