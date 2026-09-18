import math

from . import config, db


def consolidate(dishes: list[dict]) -> dict:
    """dishes: [{"recipe_id": int, "times_per_week": int}]

    Returns a dict with the rounded-to-package shopping list and totals,
    per docs/SPEC.md section 5.1.
    """
    needed: dict[int, float] = {}
    for dish in dishes:
        ingredients = db.get_recipe_ingredients(dish["recipe_id"])
        for ing in ingredients:
            if ing["product_id"] is None:
                continue
            needed[ing["product_id"]] = (
                needed.get(ing["product_id"], 0.0) + ing["quantity"] * dish["times_per_week"]
            )

    items = []
    order_total = 0.0
    known_price_count = 0
    for product_id, quantity_needed in needed.items():
        product = db.get_product(product_id)
        package_count = max(1, math.ceil(quantity_needed / product["package_size"]))
        quantity_to_buy = package_count * product["package_size"]
        if product["price_czk"] is not None:
            line_total = package_count * product["price_czk"]
            order_total += line_total
            known_price_count += 1
        else:
            line_total = None
        items.append(
            {
                "product_id": product_id,
                "quantity_needed": quantity_needed,
                "package_count": package_count,
                "quantity_to_buy": quantity_to_buy,
                "unit_price_snapshot": product["price_czk"],
                "line_total_snapshot": line_total,
            }
        )

    total_count = len(items)
    price_per_day = order_total / config.PLANNING_DAYS if total_count else 0.0
    return {
        "items": items,
        "order_total": order_total,
        "price_per_day": price_per_day,
        "known_price_count": known_price_count,
        "total_count": total_count,
    }


def aggregate_nutrition(order_ids: list[int]) -> dict:
    """Aggregate calories/protein/fat/carbs across the dishes of the given
    past orders, using CURRENT product data (docs/SPEC.md section 5.4)."""
    totals = {"calories": 0.0, "protein": 0.0, "fat": 0.0, "carbs": 0.0}
    considered_count = 0
    missing_count = 0
    dish_count = 0
    dates = []

    for order_id in order_ids:
        order = db.get_order(order_id)
        if order is None:
            continue
        dates.append(order["created_at"])
        for dish in db.get_order_dishes(order_id):
            dish_count += 1
            times = dish["times_per_week"]
            for ing in db.get_recipe_ingredients(dish["recipe_id"]):
                if ing["product_id"] is None:
                    continue
                product = db.get_product(ing["product_id"])
                considered_count += 1

                if product["measure_domain"] == "weight":
                    grams = ing["quantity"]
                else:
                    if product["avg_unit_weight_g"] is None:
                        missing_count += 1
                        continue
                    grams = ing["quantity"] * product["avg_unit_weight_g"]

                nutrients = (
                    product["calories_per_100"],
                    product["protein_per_100"],
                    product["fat_per_100"],
                    product["carbs_per_100"],
                )
                if any(n is None for n in nutrients):
                    missing_count += 1
                    continue

                factor = grams / 100.0 * times
                totals["calories"] += nutrients[0] * factor
                totals["protein"] += nutrients[1] * factor
                totals["fat"] += nutrients[2] * factor
                totals["carbs"] += nutrients[3] * factor

    return {
        "totals": totals,
        "considered_count": considered_count,
        "missing_count": missing_count,
        "dish_count": dish_count,
        "order_count": len(order_ids),
        "dates": sorted(dates),
    }
