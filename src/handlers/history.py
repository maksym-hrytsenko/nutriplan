from aiogram import F, Router
from aiogram.fsm.context import FSMContext
from aiogram.types import CallbackQuery

from .. import calc, config, db, keyboards
from ..formatting import format_date, format_price, format_quantity

router = Router()


def render_order_detail(order_id: int) -> tuple[str, object]:
    order = db.get_order(order_id)
    if order is None:
        return "Замовлення не знайдено.", keyboards.back_kb("menu:history")

    dishes = db.get_order_dishes(order_id)
    items = db.get_order_shopping_items(order_id)

    lines = [f"<b>Замовлення від {format_date(order['created_at'])}</b>", ""]
    lines.append("Страви: " + ", ".join(f"{d['recipe_title']} ×{d['times_per_week']}" for d in dishes))
    lines.append("")
    lines.append("Список покупок:")

    known = 0
    total = 0.0
    for it in items:
        brand = f" ({it['product_brand']})" if it["product_brand"] else ""
        qty = format_quantity(it["quantity_to_buy"], it["measure_domain"])
        price = format_price(it["line_total_snapshot"])
        if it["line_total_snapshot"] is not None:
            known += 1
            total += it["line_total_snapshot"]
        lines.append(f"• {it['product_name']}{brand} — {qty} — {price}")

    if not items:
        lines.append("(немає позицій — жоден інгредієнт обраних страв не прив'язаний до каталогу)")

    lines.append("")
    if items and known < len(items):
        lines.append(f"Разом ≈ {total:.0f} Kč (враховано {known} з {len(items)} позицій із відомою ціною)")
    else:
        lines.append(f"Разом ≈ {total:.0f} Kč")
    lines.append(f"≈ {total / config.PLANNING_DAYS:.0f} Kč на день")

    kb = keyboards.build_list_kb(
        [],
        0,
        1,
        "noop",
        extra_rows=[
            [("👀 Переглянути рецепти замовлення", f"hviewrecipes:{order_id}")],
            [("🔁 Повторити покупку", f"hrepeat:{order_id}")],
            [("📜 Історія", "menu:history")],
        ],
    )
    return "\n".join(lines), kb


def render_order_recipes_screen(order_id: int) -> tuple[str, object]:
    dishes = db.get_order_dishes(order_id)
    items = [(f"👀 {d['recipe_title']} (×{d['times_per_week']})", f"rv:{d['recipe_id']}:hist:{order_id}") for d in dishes]
    kb = keyboards.build_list_kb(items, 0, 1, "noop", extra_rows=[[("⬅️ Назад", f"hview:{order_id}")]])
    return "Страви цього замовлення:", kb


async def _render_list(page: int) -> tuple[str, object]:
    count = db.count_orders()
    if count == 0:
        return "Замовлень ще немає.", keyboards.build_list_kb(
            [], 0, 1, "noop", extra_rows=[[("🛒 Створити нове замовлення", "menu:order")], [("⬅️ Назад", "menu:main")]]
        )

    pages = keyboards.total_pages(count)
    page = max(0, min(page, pages - 1))
    orders = db.list_orders(page, config.PAGE_SIZE)
    items = [(f"{format_date(o['created_at'])} — {o['summary'] or '(без страв)'}", f"hview:{o['id']}") for o in orders]
    kb = keyboards.build_list_kb(items, page, pages, "hpg", extra_rows=[[("⬅️ Назад", "menu:main")]])
    return f"Історія замовлень — стор. {page + 1}/{pages}:", kb


@router.callback_query(F.data == "menu:history")
async def open_history(callback: CallbackQuery, state: FSMContext) -> None:
    text, kb = await _render_list(0)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data.startswith("hpg:"))
async def paginate_history(callback: CallbackQuery, state: FSMContext) -> None:
    page = int(callback.data.split(":")[1])
    text, kb = await _render_list(page)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data.startswith("hview:"))
async def view_order(callback: CallbackQuery, state: FSMContext) -> None:
    order_id = int(callback.data.split(":")[1])
    text, kb = render_order_detail(order_id)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data.startswith("hviewrecipes:"))
async def view_order_recipes(callback: CallbackQuery, state: FSMContext) -> None:
    order_id = int(callback.data.split(":")[1])
    text, kb = render_order_recipes_screen(order_id)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data.startswith("hrepeat:"))
async def repeat_order(callback: CallbackQuery, state: FSMContext) -> None:
    order_id = int(callback.data.split(":")[1])
    dishes = db.get_order_dishes(order_id)
    if not dishes:
        await callback.answer("У цьому замовленні немає страв", show_alert=True)
        return
    dish_payload = [{"recipe_id": d["recipe_id"], "times_per_week": d["times_per_week"]} for d in dishes]
    result = calc.consolidate(dish_payload)
    new_order_id = db.create_order(dish_payload, result["items"])
    text, kb = render_order_detail(new_order_id)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer("Створено нове замовлення за поточними цінами")
