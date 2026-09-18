from aiogram import F, Router
from aiogram.fsm.context import FSMContext
from aiogram.types import CallbackQuery, Message

from .. import calc, config, db, keyboards
from ..states import OrderStates

router = Router()


async def render_pick_screen(state: FSMContext) -> tuple[str, object]:
    data = await state.get_data()
    dishes = data.get("draft_dishes", [])
    page = data.get("pick_page", 0)

    count = db.count_recipes()
    if count == 0:
        text = "У вас ще немає жодного рецепта."
        kb = keyboards.build_list_kb(
            [], 0, 1, "noop",
            extra_rows=[[("📸 Додати рецепт", "menu:add_recipe")], [("⬅️ Назад", "menu:main")]],
        )
        return text, kb

    pages = keyboards.total_pages(count)
    page = max(0, min(page, pages - 1))
    await state.update_data(pick_page=page)
    recipes = db.list_recipes(page, config.PAGE_SIZE)

    dish_map = {d["recipe_id"]: d["times_per_week"] for d in dishes}
    items = []
    for r in recipes:
        if r["id"] in dish_map:
            items.append((f"✅ {r['title']} (×{dish_map[r['id']]})", f"opick:{r['id']}"))
        else:
            items.append((r["title"], f"opick:{r['id']}"))

    summary = ""
    if dishes:
        titles = [f"{db.get_recipe(d['recipe_id'])['title']} ×{d['times_per_week']}" for d in dishes]
        summary = "Обрано: " + ", ".join(titles) + "\n\n"

    text = f"{summary}Оберіть страву — стор. {page + 1}/{pages}:"
    extra_rows = []
    if dishes:
        extra_rows.append([("✅ Готово", "odone")])
    extra_rows.append([("❌ Скасувати замовлення", "ocancel_a")])
    kb = keyboards.build_list_kb(items, page, pages, "opg", extra_rows=extra_rows)
    return text, kb


def render_count_screen(recipe_id: int, title: str) -> tuple[str, object]:
    text = f"Скільки разів готуватимете «{title}» цього тижня?"
    items = [(str(n), f"ocnt:{recipe_id}:{n}") for n in (1, 2, 3, 4, 5)]
    kb = keyboards.build_list_kb(
        items, 0, 1, "noop",
        extra_rows=[[("✏️ Інше число", f"ocnt:{recipe_id}:custom")], [("⬅️ Назад", "obacka")]],
    )
    return text, kb


async def render_confirm_screen(state: FSMContext) -> tuple[str, object]:
    data = await state.get_data()
    dishes = data.get("draft_dishes", [])
    lines = ["Підсумок замовлення:", ""]
    items = []
    for d in dishes:
        recipe = db.get_recipe(d["recipe_id"])
        lines.append(f"• {recipe['title']} ×{d['times_per_week']}")
        items.append((f"👀 Рецепт: {recipe['title']}", f"rv:{d['recipe_id']}:oc"))
    kb = keyboards.build_list_kb(
        items, 0, 1, "noop",
        extra_rows=[
            [("✅ Підтвердити замовлення", "oconfirm")],
            [("➕ Додати ще страву", "oaddmore")],
            [("❌ Скасувати замовлення", "ocancel_c")],
        ],
    )
    return "\n".join(lines), kb


async def _apply_count(state: FSMContext, recipe_id: int, times: int) -> None:
    data = await state.get_data()
    dishes = [d for d in data.get("draft_dishes", []) if d["recipe_id"] != recipe_id]
    dishes.append({"recipe_id": recipe_id, "times_per_week": times})
    await state.update_data(draft_dishes=dishes)


@router.callback_query(F.data == "menu:order")
async def start_order(callback: CallbackQuery, state: FSMContext) -> None:
    await state.set_state(OrderStates.picking)
    await state.update_data(draft_dishes=[], pick_page=0)
    text, kb = await render_pick_screen(state)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data.startswith("opg:"))
async def paginate_pick(callback: CallbackQuery, state: FSMContext) -> None:
    await state.update_data(pick_page=int(callback.data.split(":")[1]))
    text, kb = await render_pick_screen(state)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data.startswith("opick:"))
async def pick_recipe(callback: CallbackQuery, state: FSMContext) -> None:
    recipe_id = int(callback.data.split(":")[1])
    recipe = db.get_recipe(recipe_id)
    text, kb = render_count_screen(recipe_id, recipe["title"])
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data.startswith("ocnt:"))
async def set_count(callback: CallbackQuery, state: FSMContext) -> None:
    _, recipe_id_s, value = callback.data.split(":")
    recipe_id = int(recipe_id_s)
    if value == "custom":
        await state.update_data(pending_recipe_id=recipe_id)
        await state.set_state(OrderStates.choosing_count)
        recipe = db.get_recipe(recipe_id)
        await callback.message.edit_text(
            f"Введіть число — скільки разів готуватимете «{recipe['title']}» цього тижня:",
            reply_markup=keyboards.back_kb("obacka"),
        )
        await callback.answer()
        return
    await _apply_count(state, recipe_id, int(value))
    await state.set_state(OrderStates.picking)
    text, kb = await render_pick_screen(state)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.message(OrderStates.choosing_count)
async def custom_count_input(message: Message, state: FSMContext) -> None:
    text = (message.text or "").strip()
    if not text.isdigit() or int(text) <= 0:
        await message.answer(
            "Введіть ціле додатне число, наприклад 3.",
            reply_markup=keyboards.back_kb("obacka"),
        )
        return
    data = await state.get_data()
    recipe_id = data.get("pending_recipe_id")
    await _apply_count(state, recipe_id, int(text))
    await state.set_state(OrderStates.picking)
    text_out, kb = await render_pick_screen(state)
    await message.answer(text_out, reply_markup=kb)


@router.callback_query(F.data == "obacka")
async def back_to_pick(callback: CallbackQuery, state: FSMContext) -> None:
    await state.set_state(OrderStates.picking)
    text, kb = await render_pick_screen(state)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data == "odone")
async def dishes_done(callback: CallbackQuery, state: FSMContext) -> None:
    data = await state.get_data()
    if not data.get("draft_dishes"):
        await callback.answer("Додайте хоч одну страву", show_alert=True)
        return
    text, kb = await render_confirm_screen(state)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data == "oaddmore")
async def add_more(callback: CallbackQuery, state: FSMContext) -> None:
    text, kb = await render_pick_screen(state)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data == "ocancel_a")
async def ask_cancel_a(callback: CallbackQuery, state: FSMContext) -> None:
    await callback.message.edit_text(
        "Скасувати замовлення? Прогрес буде втрачено.",
        reply_markup=keyboards.confirm_kb("oyescancel", "onocancel_a"),
    )
    await callback.answer()


@router.callback_query(F.data == "ocancel_c")
async def ask_cancel_c(callback: CallbackQuery, state: FSMContext) -> None:
    await callback.message.edit_text(
        "Скасувати замовлення? Прогрес буде втрачено.",
        reply_markup=keyboards.confirm_kb("oyescancel", "onocancel_c"),
    )
    await callback.answer()


@router.callback_query(F.data == "onocancel_a")
async def no_cancel_a(callback: CallbackQuery, state: FSMContext) -> None:
    text, kb = await render_pick_screen(state)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data == "onocancel_c")
async def no_cancel_c(callback: CallbackQuery, state: FSMContext) -> None:
    text, kb = await render_confirm_screen(state)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data == "oyescancel")
async def yes_cancel(callback: CallbackQuery, state: FSMContext) -> None:
    await state.clear()
    await callback.message.edit_text("Головне меню. Оберіть дію:", reply_markup=keyboards.main_menu_kb())
    await callback.answer()


@router.callback_query(F.data == "oconfirm")
async def confirm_order(callback: CallbackQuery, state: FSMContext) -> None:
    data = await state.get_data()
    dishes = data.get("draft_dishes", [])
    if not dishes:
        await callback.answer("Немає обраних страв", show_alert=True)
        return
    result = calc.consolidate(dishes)
    order_id = db.create_order(dishes, result["items"])
    await state.clear()

    from .history import render_order_detail

    text, kb = render_order_detail(order_id)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()
