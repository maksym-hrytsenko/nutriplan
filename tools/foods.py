#!/usr/bin/env python3
"""Builds NutriPlan's generic food base from USDA FoodData Central (SR Legacy, public domain).

    python3 tools/foods.py <path to the unpacked FoodData_Central_sr_legacy_food_csv_2018-04>

Reads the curated list `tools/foods.csv` (key, exact USDA description, group, portion, NOVA
group, flags, names in uk/ru/en/cs) and writes
`Sources/NutriPlanCore/Resources/Foods/foods.json` with nutrients per 100 g (or 100 ml).
The USDA download is not committed: get it from https://fdc.nal.usda.gov/download-datasets.
Standard library only.
"""
import csv
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CURATED = ROOT / "tools" / "foods.csv"
OUT = ROOT / "Sources" / "NutriPlanCore" / "Resources" / "Foods" / "foods.json"

# USDA nutrient id -> (our key, factor to our unit)
NUTRIENTS = {
    "1008": ("kcal", 1.0),
    "1003": ("protein", 1.0),
    "1004": ("fat", 1.0),
    "1258": ("saturated_fat", 1.0),
    "1257": ("trans_fat", 1.0),
    "1005": ("carbs", 1.0),
    "2000": ("sugars", 1.0),
    "1235": ("added_sugars", 1.0),
    "1079": ("fiber", 1.0),
    "1093": ("salt", 2.5 / 1000),  # sodium mg -> salt g
    "1092": ("potassium", 1.0),     # mg
    "1087": ("calcium", 1.0),       # mg
    "1089": ("iron", 1.0),          # mg
    "1114": ("vitamin_d", 1.0),     # µg
    "1057": ("caffeine", 1.0),      # mg
    "1018": ("alcohol", 1.0),       # g
    "1051": ("water", 1.0),         # g, becomes fluid ml for drinks
}


def main(usda_dir: Path) -> int:
    foods = {}
    with open(usda_dir / "food.csv", encoding="utf-8") as f:
        for row in csv.DictReader(f):
            foods[row["description"].strip().lower()] = row["fdc_id"]

    curated = list(csv.DictReader(open(CURATED, encoding="utf-8")))
    wanted = {}
    missing = []
    for row in curated:
        fdc = foods.get(row["usda_description"].strip().lower())
        if fdc is None:
            words = row["usda_description"].lower().replace(",", " ").split()[:2]
            candidates = [d for d in foods if all(w in d for w in words)][:8]
            missing.append((row["key"], row["usda_description"], candidates))
        else:
            wanted[fdc] = row
    if missing:
        for key, description, candidates in missing:
            print(f"MISSING {key}: {description}")
            for candidate in candidates:
                print(f"    {candidate}")
        return 1

    values = {fdc: {} for fdc in wanted}
    with open(usda_dir / "food_nutrient.csv", encoding="utf-8") as f:
        for row in csv.DictReader(f):
            fdc = row["fdc_id"]
            if fdc in values and row["nutrient_id"] in NUTRIENTS:
                key, factor = NUTRIENTS[row["nutrient_id"]]
                values[fdc][key] = round(float(row["amount"]) * factor, 3)

    result = []
    for fdc, row in wanted.items():
        n = dict(values[fdc])
        drink = row["drink"] == "1"
        water = n.pop("water", None)
        if drink and water is not None:
            n["fluid"] = water
        if row["free_sugars"] == "all" and "sugars" in n:
            n["added_sugars"] = n["sugars"]
        elif "added_sugars" not in n:
            # Intrinsic and milk sugars are not free sugars (WHO); the curated list marks the rest.
            n["added_sugars"] = 0.0
        for key in ("caffeine", "alcohol", "trans_fat"):
            n.setdefault(key, 0.0)
        result.append({
            "key": row["key"],
            "fdc_id": int(fdc),
            "group": row["group"],
            "names": {lang: row[lang] for lang in ("uk", "ru", "en", "cs")},
            "portion_g": float(row["portion_g"]),
            "portion": row["portion"],
            "nova": int(row["nova"]),
            "fruit_veg": row["fruit_veg"] == "1",
            "drink": drink,
            "per100": dict(sorted(n.items())),
        })

    OUT.parent.mkdir(parents=True, exist_ok=True)
    payload = {
        "source": "USDA FoodData Central, SR Legacy (April 2018), public domain (CC0 1.0)",
        "foods": result,
    }
    OUT.write_text(json.dumps(payload, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"{len(result)} foods -> {OUT.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(Path(sys.argv[1])))
