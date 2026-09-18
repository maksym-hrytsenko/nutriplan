import sqlite3
from pathlib import Path

from . import config

SCHEMA_PATH = Path(__file__).parent / "schema.sql"


def get_connection() -> sqlite3.Connection:
    conn = sqlite3.connect(config.DB_PATH)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    return conn


def init_db() -> None:
    with get_connection() as conn:
        conn.executescript(SCHEMA_PATH.read_text(encoding="utf-8"))


# ---------- products ----------

def count_products(search: str | None = None) -> int:
    with get_connection() as conn:
        if search:
            row = conn.execute(
                "SELECT COUNT(*) AS c FROM products WHERE name_cz LIKE ?",
                (f"%{search}%",),
            ).fetchone()
        else:
            row = conn.execute("SELECT COUNT(*) AS c FROM products").fetchone()
        return row["c"]


def list_products(page: int, page_size: int, search: str | None = None) -> list[sqlite3.Row]:
    offset = page * page_size
    with get_connection() as conn:
        if search:
            return conn.execute(
                "SELECT * FROM products WHERE name_cz LIKE ? ORDER BY name_cz LIMIT ? OFFSET ?",
                (f"%{search}%", page_size, offset),
            ).fetchall()
        return conn.execute(
            "SELECT * FROM products ORDER BY name_cz LIMIT ? OFFSET ?",
            (page_size, offset),
        ).fetchall()


def get_product(product_id: int) -> sqlite3.Row | None:
    with get_connection() as conn:
        return conn.execute("SELECT * FROM products WHERE id = ?", (product_id,)).fetchone()


def get_all_products() -> list[sqlite3.Row]:
    with get_connection() as conn:
        return conn.execute("SELECT * FROM products ORDER BY id").fetchall()


# ---------- recipes ----------

def create_recipe(title: str, instructions: str, ingredients: list[dict]) -> int:
    with get_connection() as conn:
        cur = conn.execute(
            "INSERT INTO recipes (title, instructions) VALUES (?, ?)",
            (title, instructions),
        )
        recipe_id = cur.lastrowid
        for ing in ingredients:
            conn.execute(
                """INSERT INTO recipe_ingredients
                   (recipe_id, product_id, ingredient_name_raw, quantity, unit_note)
                   VALUES (?, ?, ?, ?, ?)""",
                (
                    recipe_id,
                    ing.get("product_id"),
                    ing["ingredient_name_raw"],
                    ing["quantity"],
                    ing.get("unit_note"),
                ),
            )
        conn.commit()
        return recipe_id


def count_recipes() -> int:
    with get_connection() as conn:
        return conn.execute("SELECT COUNT(*) AS c FROM recipes").fetchone()["c"]


def list_recipes(page: int, page_size: int) -> list[sqlite3.Row]:
    offset = page * page_size
    with get_connection() as conn:
        return conn.execute(
            "SELECT * FROM recipes ORDER BY title LIMIT ? OFFSET ?",
            (page_size, offset),
        ).fetchall()


def get_recipe(recipe_id: int) -> sqlite3.Row | None:
    with get_connection() as conn:
        return conn.execute("SELECT * FROM recipes WHERE id = ?", (recipe_id,)).fetchone()


def get_recipe_ingredients(recipe_id: int) -> list[sqlite3.Row]:
    with get_connection() as conn:
        return conn.execute(
            """SELECT ri.*, p.name_cz AS product_name, p.brand AS product_brand
               FROM recipe_ingredients ri
               LEFT JOIN products p ON p.id = ri.product_id
               WHERE ri.recipe_id = ?
               ORDER BY ri.id""",
            (recipe_id,),
        ).fetchall()


# ---------- orders ----------

def create_order(dishes: list[dict], shopping_items: list[dict]) -> int:
    """dishes: [{recipe_id, times_per_week}]
    shopping_items: [{product_id, quantity_needed, package_count, quantity_to_buy,
                       unit_price_snapshot, line_total_snapshot}]
    """
    with get_connection() as conn:
        cur = conn.execute("INSERT INTO orders DEFAULT VALUES")
        order_id = cur.lastrowid
        for d in dishes:
            conn.execute(
                "INSERT INTO order_dishes (order_id, recipe_id, times_per_week) VALUES (?, ?, ?)",
                (order_id, d["recipe_id"], d["times_per_week"]),
            )
        for item in shopping_items:
            conn.execute(
                """INSERT INTO order_shopping_items
                   (order_id, product_id, quantity_needed, package_count, quantity_to_buy,
                    unit_price_snapshot, line_total_snapshot)
                   VALUES (?, ?, ?, ?, ?, ?, ?)""",
                (
                    order_id,
                    item["product_id"],
                    item["quantity_needed"],
                    item["package_count"],
                    item["quantity_to_buy"],
                    item.get("unit_price_snapshot"),
                    item.get("line_total_snapshot"),
                ),
            )
        conn.commit()
        return order_id


def count_orders() -> int:
    with get_connection() as conn:
        return conn.execute("SELECT COUNT(*) AS c FROM orders").fetchone()["c"]


def list_orders(page: int, page_size: int) -> list[sqlite3.Row]:
    offset = page * page_size
    with get_connection() as conn:
        return conn.execute(
            """SELECT o.id, o.created_at,
                      GROUP_CONCAT(r.title || ' ×' || od.times_per_week, ', ') AS summary
               FROM orders o
               LEFT JOIN order_dishes od ON od.order_id = o.id
               LEFT JOIN recipes r ON r.id = od.recipe_id
               GROUP BY o.id
               ORDER BY o.created_at DESC
               LIMIT ? OFFSET ?""",
            (page_size, offset),
        ).fetchall()


def get_order(order_id: int) -> sqlite3.Row | None:
    with get_connection() as conn:
        return conn.execute("SELECT * FROM orders WHERE id = ?", (order_id,)).fetchone()


def get_order_dishes(order_id: int) -> list[sqlite3.Row]:
    with get_connection() as conn:
        return conn.execute(
            """SELECT od.*, r.title AS recipe_title
               FROM order_dishes od
               JOIN recipes r ON r.id = od.recipe_id
               WHERE od.order_id = ?
               ORDER BY od.id""",
            (order_id,),
        ).fetchall()


def get_order_shopping_items(order_id: int) -> list[sqlite3.Row]:
    with get_connection() as conn:
        return conn.execute(
            """SELECT osi.*, p.name_cz AS product_name, p.brand AS product_brand,
                      p.measure_domain AS measure_domain
               FROM order_shopping_items osi
               JOIN products p ON p.id = osi.product_id
               WHERE osi.order_id = ?
               ORDER BY p.name_cz""",
            (order_id,),
        ).fetchall()
