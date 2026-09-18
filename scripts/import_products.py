"""Разовий/періодичний імпорт каталогу товарів з CSV у SQLite (docs/SPEC.md, розділ 2).

Використання:
    python -m scripts.import_products data/products_seed.csv

Формат CSV (заголовок обов'язковий): name_cz,brand,measure_domain,package_size,
avg_unit_weight_g,price_czk,calories_per_100,protein_per_100,fat_per_100,carbs_per_100,category

Порожні клітинки трактуються як NULL. Кожен запуск ДОДАЄ рядки з файлу як нові товари —
скрипт не робить upsert за назвою, тож повторний імпорт того самого файлу задублює товари.
"""
import csv
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from src import db  # noqa: E402


def _to_float(value: str) -> float | None:
    value = (value or "").strip()
    return float(value) if value else None


def import_csv(path: Path) -> int:
    db.init_db()
    count = 0
    with open(path, newline="", encoding="utf-8") as f, db.get_connection() as conn:
        reader = csv.DictReader(f)
        for row in reader:
            conn.execute(
                """INSERT INTO products
                   (name_cz, brand, measure_domain, package_size, avg_unit_weight_g,
                    price_czk, calories_per_100, protein_per_100, fat_per_100, carbs_per_100, category)
                   VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
                (
                    row["name_cz"].strip(),
                    (row.get("brand") or "").strip() or None,
                    row["measure_domain"].strip(),
                    _to_float(row["package_size"]),
                    _to_float(row.get("avg_unit_weight_g", "")),
                    _to_float(row.get("price_czk", "")),
                    _to_float(row.get("calories_per_100", "")),
                    _to_float(row.get("protein_per_100", "")),
                    _to_float(row.get("fat_per_100", "")),
                    _to_float(row.get("carbs_per_100", "")),
                    (row.get("category") or "").strip() or None,
                ),
            )
            count += 1
        conn.commit()
    return count


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("Використання: python -m scripts.import_products <файл.csv>")
        raise SystemExit(1)
    imported = import_csv(Path(sys.argv[1]))
    print(f"Імпортовано товарів: {imported}")
