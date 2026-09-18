import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import pytest

from src import config, db


@pytest.fixture()
def test_db(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "DB_PATH", str(tmp_path / "test.db"))
    db.init_db()
    return db


@pytest.fixture()
def sample_catalog(test_db):
    with test_db.get_connection() as conn:
        eggs = conn.execute(
            """INSERT INTO products (name_cz, brand, measure_domain, package_size,
               avg_unit_weight_g, price_czk, calories_per_100, protein_per_100, fat_per_100, carbs_per_100)
               VALUES ('Vejce M', 'Tesco', 'count', 10, 55, 69, 143, 13, 10, 1)"""
        ).lastrowid
        flour = conn.execute(
            """INSERT INTO products (name_cz, brand, measure_domain, package_size,
               price_czk, calories_per_100, protein_per_100, fat_per_100, carbs_per_100)
               VALUES ('Hladká mouka', 'Tesco', 'weight', 1000, 20, 364, 10, 1, 76)"""
        ).lastrowid
        no_price = conn.execute(
            """INSERT INTO products (name_cz, brand, measure_domain, package_size)
               VALUES ('Sůl', 'Tesco', 'weight', 1000)"""
        ).lastrowid
        no_nutrition = conn.execute(
            """INSERT INTO products (name_cz, brand, measure_domain, package_size, price_czk)
               VALUES ('Koření směs', 'Kotányi', 'weight', 50, 40)"""
        ).lastrowid
        conn.commit()
    return {
        "eggs": eggs,
        "flour": flour,
        "no_price": no_price,
        "no_nutrition": no_nutrition,
    }
