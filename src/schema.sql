PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS products (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name_cz TEXT NOT NULL,
    brand TEXT,
    measure_domain TEXT NOT NULL CHECK (measure_domain IN ('weight', 'count')),
    package_size REAL NOT NULL,
    avg_unit_weight_g REAL,
    price_czk REAL,
    calories_per_100 REAL,
    protein_per_100 REAL,
    fat_per_100 REAL,
    carbs_per_100 REAL,
    category TEXT,
    updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS recipes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    title TEXT NOT NULL,
    instructions TEXT NOT NULL,
    created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS recipe_ingredients (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    recipe_id INTEGER NOT NULL REFERENCES recipes(id) ON DELETE CASCADE,
    product_id INTEGER REFERENCES products(id) ON DELETE SET NULL,
    ingredient_name_raw TEXT NOT NULL,
    quantity REAL NOT NULL,
    unit_note TEXT
);

CREATE TABLE IF NOT EXISTS orders (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS order_dishes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    order_id INTEGER NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
    recipe_id INTEGER NOT NULL REFERENCES recipes(id),
    times_per_week INTEGER NOT NULL CHECK (times_per_week > 0)
);

CREATE TABLE IF NOT EXISTS order_shopping_items (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    order_id INTEGER NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
    product_id INTEGER NOT NULL REFERENCES products(id),
    quantity_needed REAL NOT NULL,
    package_count INTEGER NOT NULL,
    quantity_to_buy REAL NOT NULL,
    unit_price_snapshot REAL,
    line_total_snapshot REAL
);

CREATE INDEX IF NOT EXISTS idx_recipe_ingredients_recipe ON recipe_ingredients(recipe_id);
CREATE INDEX IF NOT EXISTS idx_order_dishes_order ON order_dishes(order_id);
CREATE INDEX IF NOT EXISTS idx_order_shopping_items_order ON order_shopping_items(order_id);
