"""Додає кілька тестових рецептів напряму в БД (без фото/LLM) — щоб можна було
одразу перевірити флоу "Нове замовлення" на щойно імпортованому каталозі.

Використання:
    python -m scripts.seed_sample_recipes
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from src import db  # noqa: E402


def _product_id(conn, name_cz: str) -> int:
    row = conn.execute("SELECT id FROM products WHERE name_cz = ?", (name_cz,)).fetchone()
    if row is None:
        raise SystemExit(f"Товар «{name_cz}» не знайдено в каталозі — спочатку запустіть import_products.py")
    return row["id"]


def main() -> None:
    db.init_db()
    with db.get_connection() as conn:
        eggs = _product_id(conn, "Vejce M")
        butter = _product_id(conn, "Máslo")
        salt = _product_id(conn, "Sůl jedlá")
        chicken = _product_id(conn, "Kuřecí prsní řízky")
        rice = _product_id(conn, "Rýže dlouhozrnná")
        onion = _product_id(conn, "Cibule žlutá")
        pepper = _product_id(conn, "Paprika červená")
        oil = _product_id(conn, "Olivový olej extra panenský")

    db.create_recipe(
        "Омлет з 3 яєць",
        "1. Розбити яйця, посолити, збити виделкою.\n"
        "2. Розтопити масло на сковороді.\n"
        "3. Вилити яйця, смажити на середньому вогні 3-4 хв до готовності.",
        [
            {"product_id": eggs, "ingredient_name_raw": "яйця", "quantity": 3, "unit_note": "шт"},
            {"product_id": butter, "ingredient_name_raw": "масло", "quantity": 15, "unit_note": "г"},
            {"product_id": salt, "ingredient_name_raw": "сіль", "quantity": 2, "unit_note": "г"},
        ],
    )

    db.create_recipe(
        "Курка з рисом і овочами",
        "1. Нарізати курку кубиками, обсмажити на олії 7-8 хв.\n"
        "2. Додати нарізану цибулю і перець, тушкувати 5 хв.\n"
        "3. Зварити рис окремо, подавати разом.",
        [
            {"product_id": chicken, "ingredient_name_raw": "куряче філе", "quantity": 300, "unit_note": "г"},
            {"product_id": rice, "ingredient_name_raw": "рис", "quantity": 150, "unit_note": "г"},
            {"product_id": onion, "ingredient_name_raw": "цибуля", "quantity": 100, "unit_note": "г"},
            {"product_id": pepper, "ingredient_name_raw": "перець", "quantity": 100, "unit_note": "г"},
            {"product_id": oil, "ingredient_name_raw": "олія", "quantity": 20, "unit_note": "г"},
        ],
    )
    print("Додано тестові рецепти: «Омлет з 3 яєць», «Курка з рисом і овочами».")


if __name__ == "__main__":
    main()
