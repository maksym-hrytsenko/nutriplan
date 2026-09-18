from src import calc, db


def _make_recipe(test_db, title, ingredients):
    return db.create_recipe(title, "кроки", ingredients)


def test_consolidate_rounds_up_to_whole_packages(test_db, sample_catalog):
    recipe_id = _make_recipe(
        test_db,
        "Омлет",
        [
            {"product_id": sample_catalog["eggs"], "ingredient_name_raw": "яйця", "quantity": 3, "unit_note": "шт"},
        ],
    )
    result = calc.consolidate([{"recipe_id": recipe_id, "times_per_week": 3}])
    item = result["items"][0]
    assert item["quantity_needed"] == 9
    assert item["package_count"] == 1
    assert item["quantity_to_buy"] == 10
    assert item["line_total_snapshot"] == 69


def test_consolidate_sums_same_product_across_dishes(test_db, sample_catalog):
    recipe_a = _make_recipe(
        test_db, "Страва А",
        [{"product_id": sample_catalog["flour"], "ingredient_name_raw": "борошно", "quantity": 400, "unit_note": "г"}],
    )
    recipe_b = _make_recipe(
        test_db, "Страва Б",
        [{"product_id": sample_catalog["flour"], "ingredient_name_raw": "борошно", "quantity": 300, "unit_note": "г"}],
    )
    result = calc.consolidate(
        [
            {"recipe_id": recipe_a, "times_per_week": 2},
            {"recipe_id": recipe_b, "times_per_week": 1},
        ]
    )
    assert len(result["items"]) == 1
    item = result["items"][0]
    # 400*2 + 300*1 = 1100 -> 2 packages of 1000g
    assert item["quantity_needed"] == 1100
    assert item["package_count"] == 2
    assert item["quantity_to_buy"] == 2000


def test_consolidate_skips_unmatched_ingredients(test_db, sample_catalog):
    recipe_id = _make_recipe(
        test_db, "Страва з екзотикою",
        [
            {"product_id": sample_catalog["flour"], "ingredient_name_raw": "борошно", "quantity": 100, "unit_note": "г"},
            {"product_id": None, "ingredient_name_raw": "шафран", "quantity": 1, "unit_note": "щіпка"},
        ],
    )
    result = calc.consolidate([{"recipe_id": recipe_id, "times_per_week": 1}])
    assert len(result["items"]) == 1
    assert result["items"][0]["product_id"] == sample_catalog["flour"]


def test_consolidate_handles_unknown_price(test_db, sample_catalog):
    recipe_id = _make_recipe(
        test_db, "Суп",
        [{"product_id": sample_catalog["no_price"], "ingredient_name_raw": "сіль", "quantity": 5, "unit_note": "г"}],
    )
    result = calc.consolidate([{"recipe_id": recipe_id, "times_per_week": 1}])
    item = result["items"][0]
    assert item["line_total_snapshot"] is None
    assert result["order_total"] == 0
    assert result["known_price_count"] == 0
    assert result["total_count"] == 1


def test_price_per_day_is_total_over_seven(test_db, sample_catalog):
    recipe_id = _make_recipe(
        test_db, "Хліб",
        [{"product_id": sample_catalog["flour"], "ingredient_name_raw": "борошно", "quantity": 1000, "unit_note": "г"}],
    )
    result = calc.consolidate([{"recipe_id": recipe_id, "times_per_week": 1}])
    assert result["order_total"] == 20
    assert result["price_per_day"] == 20 / 7


def test_aggregate_nutrition_converts_count_domain_via_unit_weight(test_db, sample_catalog):
    recipe_id = _make_recipe(
        test_db, "Омлет",
        [{"product_id": sample_catalog["eggs"], "ingredient_name_raw": "яйця", "quantity": 2, "unit_note": "шт"}],
    )
    order_id = db.create_order(
        [{"recipe_id": recipe_id, "times_per_week": 1}],
        calc.consolidate([{"recipe_id": recipe_id, "times_per_week": 1}])["items"],
    )
    agg = calc.aggregate_nutrition([order_id])
    # 2 eggs * 55g = 110g -> calories = 143 * 1.1 = 157.3
    assert round(agg["totals"]["calories"], 1) == 157.3
    assert agg["missing_count"] == 0


def test_aggregate_nutrition_skips_missing_data(test_db, sample_catalog):
    recipe_id = _make_recipe(
        test_db, "Страва з приправою",
        [{"product_id": sample_catalog["no_nutrition"], "ingredient_name_raw": "суміш спецій", "quantity": 10, "unit_note": "г"}],
    )
    order_id = db.create_order(
        [{"recipe_id": recipe_id, "times_per_week": 1}],
        calc.consolidate([{"recipe_id": recipe_id, "times_per_week": 1}])["items"],
    )
    agg = calc.aggregate_nutrition([order_id])
    assert agg["totals"]["calories"] == 0
    assert agg["missing_count"] == 1
