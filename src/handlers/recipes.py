from aiogram import F, Router
from aiogram.fsm.context import FSMContext
from aiogram.types import CallbackQuery, Message

from .. import db, keyboards, llm
from ..states import RecipeAddStates

router = Router()


# ---------- shared recipe detail view (used by order.py and history.py) ----------

async def render_recipe_view(recipe_id: int, back_to: str) -> tuple[str, object]:
    recipe = db.get_recipe(recipe_id)
    if recipe is None:
        return "Рецепт не знайдено.", keyboards.back_kb(f"rvb:{back_to}")

    ingredients = db.get_recipe_ingredients(recipe_id)
    lines = [f"<b>{recipe['title']}</b>", "", "Інгредієнти:"]
    any_matched = False
    for ing in ingredients:
        if ing["product_id"] is not None:
            any_matched = True
            brand = f" ({ing['product_brand']})" if ing["product_brand"] else ""
            lines.append(f"• {ing['product_name']}{brand} — {ing['quantity']:g} {ing['unit_note'] or ''}".rstrip())
        else:
            lines.append(f"❓ {ing['ingredient_name_raw']} — не знайдено в каталозі")

    if ingredients and not any_matched:
        lines.insert(0, "⚠️ Жоден інгредієнт не прив'язано до каталогу — рецепт не додасть позицій у список покупок\n")

    lines += ["", "Кроки приготування:", recipe["instructions"] or "(не вказано)"]
    return "\n".join(lines), keyboards.back_kb(f"rvb:{back_to}")


@router.callback_query(F.data.startswith("rv:"))
async def cb_view_recipe(callback: CallbackQuery, state: FSMContext) -> None:
    _, recipe_id_s, back_to = callback.data.split(":", 2)
    text, kb = await render_recipe_view(int(recipe_id_s), back_to)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data.startswith("rvb:"))
async def cb_recipe_back(callback: CallbackQuery, state: FSMContext) -> None:
    back_to = callback.data.split(":", 1)[1]
    if back_to == "oa":
        from .order import render_pick_screen

        text, kb = await render_pick_screen(state)
    elif back_to == "oc":
        from .order import render_confirm_screen

        text, kb = await render_confirm_screen(state)
    elif back_to.startswith("hist:"):
        from .history import render_order_recipes_screen

        order_id = int(back_to.split(":")[1])
        text, kb = render_order_recipes_screen(order_id)
    else:
        text, kb = "Головне меню. Оберіть дію:", keyboards.main_menu_kb()
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


# ---------- Додати рецепт (photo -> vision LLM -> confirm -> save) ----------

def _photo_wait_kb() -> object:
    return keyboards.back_kb("raddcancel", text="❌ Скасувати")


@router.callback_query(F.data == "menu:add_recipe")
async def start_add_recipe(callback: CallbackQuery, state: FSMContext) -> None:
    if db.count_products() == 0:
        await callback.message.edit_text(
            "Каталог товарів порожній, спочатку потрібно імпортувати товари (етап розробки).",
            reply_markup=keyboards.back_kb("menu:main"),
        )
        await callback.answer()
        return
    await state.set_state(RecipeAddStates.waiting_photo)
    await callback.message.edit_text(
        "Надішліть фото або скріншот рецепта.",
        reply_markup=_photo_wait_kb(),
    )
    await callback.answer()


@router.callback_query(F.data == "raddretry")
async def retry_add_recipe(callback: CallbackQuery, state: FSMContext) -> None:
    await state.set_state(RecipeAddStates.waiting_photo)
    await callback.message.edit_text(
        "Надішліть фото ще раз (бажано чіткіше і при кращому освітленні).",
        reply_markup=_photo_wait_kb(),
    )
    await callback.answer()


@router.callback_query(F.data == "raddcancel")
async def cancel_add_recipe(callback: CallbackQuery, state: FSMContext) -> None:
    await state.clear()
    await callback.message.edit_text("Головне меню. Оберіть дію:", reply_markup=keyboards.main_menu_kb())
    await callback.answer()


@router.message(RecipeAddStates.waiting_photo, F.photo | F.document)
async def handle_recipe_photo(message: Message, state: FSMContext) -> None:
    if message.photo:
        file_id = message.photo[-1].file_id
        media_type = "image/jpeg"
    elif message.document and (message.document.mime_type or "").startswith("image/"):
        file_id = message.document.file_id
        media_type = message.document.mime_type
    else:
        await message.answer(
            "Це не схоже на зображення. Надішліть фото або скріншот рецепта.",
            reply_markup=_photo_wait_kb(),
        )
        return

    progress = await message.answer("Розпізнаю рецепт…")
    file = await message.bot.get_file(file_id)
    buf = await message.bot.download_file(file.file_path)
    image_bytes = buf.read()

    try:
        result = await llm.recognize_recipe(image_bytes, media_type, db.get_all_products())
    except llm.LLMError:
        await progress.edit_text(
            "Не вдалося розпізнати рецепт з фото 😕",
        )
        await message.answer(
            "Спробувати ще раз чи скасувати?",
            reply_markup=keyboards.confirm_kb("raddretry", "raddcancel", yes_text="🔄 Спробувати ще раз", no_text="❌ Скасувати"),
        )
        return

    title = result.get("title")
    instructions = result.get("instructions") or ""
    ingredients = result.get("ingredients") or []

    if not title:
        await progress.edit_text("Не вдалося розпізнати рецепт з фото 😕")
        await message.answer(
            "Спробувати ще раз чи скасувати?",
            reply_markup=keyboards.confirm_kb("raddretry", "raddcancel", yes_text="🔄 Спробувати ще раз", no_text="❌ Скасувати"),
        )
        return

    resolved = []
    lines = []
    missing_parts = []
    if not ingredients:
        missing_parts.append("інгредієнти")
    if not instructions.strip():
        missing_parts.append("кроки приготування")

    for ing in ingredients:
        product_id = ing.get("product_id")
        product = db.get_product(product_id) if product_id else None
        resolved.append(
            {
                "product_id": product["id"] if product else None,
                "ingredient_name_raw": ing.get("name_raw", "?"),
                "quantity": ing.get("quantity") or 0,
                "unit_note": ing.get("unit_note"),
            }
        )
        qty = ing.get("quantity")
        unit = ing.get("unit_note") or ""
        qty_text = f" ({qty:g} {unit})".rstrip() if qty is not None else ""
        if product:
            brand = f", {product['brand']}" if product["brand"] else ""
            lines.append(f"{ing.get('name_raw', '?')}{qty_text} → {product['name_cz']}{brand}")
        else:
            lines.append(f"❓ {ing.get('name_raw', '?')}{qty_text} → не знайдено в каталозі")

    await state.update_data(draft_title=title, draft_instructions=instructions, draft_ingredients=resolved)

    text_parts = [f"<b>{title}</b>", ""]
    if missing_parts:
        text_parts.append(f"⚠️ Не вдалося розпізнати: {', '.join(missing_parts)}")
        text_parts.append("")
    text_parts.append("Кроки приготування:")
    text_parts.append(instructions or "(не розпізнано)")
    text_parts.append("")
    text_parts.append("Інгредієнт → товар:")
    text_parts += (lines or ["(немає)"])

    kb = keyboards.build_list_kb(
        [],
        0,
        1,
        "noop",
        extra_rows=[
            [("✅ Зберегти рецепт" if not missing_parts else "✅ Зберегти як є", "raddsave")],
            [("🔄 Спробувати ще раз", "raddretry")],
            [("❌ Скасувати", "raddcancel")],
        ],
    )
    await progress.delete()
    await message.answer("\n".join(text_parts), reply_markup=kb)


@router.message(RecipeAddStates.waiting_photo)
async def handle_recipe_wrong_input(message: Message) -> None:
    await message.answer(
        "Надішліть фото або скріншот рецепта (або натисніть «❌ Скасувати»).",
        reply_markup=_photo_wait_kb(),
    )


@router.callback_query(F.data == "raddsave")
async def save_recipe(callback: CallbackQuery, state: FSMContext) -> None:
    data = await state.get_data()
    title = data.get("draft_title")
    instructions = data.get("draft_instructions") or ""
    ingredients = data.get("draft_ingredients") or []
    if not title:
        await callback.answer("Немає чернетки рецепта для збереження", show_alert=True)
        return

    db.create_recipe(title, instructions, ingredients)
    await state.clear()
    await callback.message.edit_text(
        f"✅ Рецепт «{title}» збережено.",
        reply_markup=keyboards.build_list_kb(
            [],
            0,
            1,
            "noop",
            extra_rows=[[("📸 Додати ще рецепт", "menu:add_recipe")], [("🏠 Меню", "menu:main")]],
        ),
    )
    await callback.answer()
