from aiogram import F, Router
from aiogram.fsm.context import FSMContext
from aiogram.types import CallbackQuery, Message

from .. import config, db, keyboards
from ..formatting import format_price
from ..states import CatalogStates

router = Router()


async def _render_list(state: FSMContext, page: int) -> tuple[str, object]:
    data = await state.get_data()
    search = data.get("catalog_search")
    count = db.count_products(search)

    if count == 0:
        if search:
            text = f"Нічого не знайдено за запитом «{search}»."
            kb = keyboards.build_list_kb(
                [], 0, 1, "cpg", extra_rows=[[("❌ Скинути пошук", "cclearsearch")], [("⬅️ Назад", "menu:main")]]
            )
        else:
            text = "Каталог товарів ще порожній. Товари додаються на етапі розробки, напряму в базу."
            kb = keyboards.back_kb("menu:main")
        return text, kb

    pages = keyboards.total_pages(count)
    page = max(0, min(page, pages - 1))
    products = db.list_products(page, config.PAGE_SIZE, search)

    header = f"Товари ({count})" + (f", пошук: «{search}»" if search else "") + f" — стор. {page + 1}/{pages}"
    items = [(p["name_cz"], f"cview:{p['id']}") for p in products]
    extra_rows = [[("🔍 Пошук", "csearch")]]
    if search:
        extra_rows.append([("❌ Скинути пошук", "cclearsearch")])
    extra_rows.append([("⬅️ Назад", "menu:main")])

    kb = keyboards.build_list_kb(items, page, pages, "cpg", extra_rows=extra_rows)
    await state.update_data(catalog_page=page)
    return header, kb


@router.callback_query(F.data == "menu:catalog")
async def open_catalog(callback: CallbackQuery, state: FSMContext) -> None:
    await state.update_data(catalog_search=None, catalog_page=0)
    text, kb = await _render_list(state, 0)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data.startswith("cpg:"))
async def paginate_catalog(callback: CallbackQuery, state: FSMContext) -> None:
    page = int(callback.data.split(":")[1])
    text, kb = await _render_list(state, page)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data == "csearch")
async def ask_search(callback: CallbackQuery, state: FSMContext) -> None:
    await state.set_state(CatalogStates.waiting_query)
    await callback.message.edit_text(
        "Введіть текст для пошуку товару за назвою:",
        reply_markup=keyboards.back_kb("ccancelsearch", text="❌ Скасувати"),
    )
    await callback.answer()


@router.callback_query(F.data == "ccancelsearch")
async def cancel_search(callback: CallbackQuery, state: FSMContext) -> None:
    await state.set_state(None)
    data = await state.get_data()
    text, kb = await _render_list(state, data.get("catalog_page", 0))
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.message(CatalogStates.waiting_query)
async def do_search(message: Message, state: FSMContext) -> None:
    await state.set_state(None)
    await state.update_data(catalog_search=message.text.strip(), catalog_page=0)
    text, kb = await _render_list(state, 0)
    await message.answer(text, reply_markup=kb)


@router.callback_query(F.data == "cclearsearch")
async def clear_search(callback: CallbackQuery, state: FSMContext) -> None:
    await state.update_data(catalog_search=None, catalog_page=0)
    text, kb = await _render_list(state, 0)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data.startswith("cview:"))
async def view_product(callback: CallbackQuery, state: FSMContext) -> None:
    product_id = int(callback.data.split(":")[1])
    p = db.get_product(product_id)
    if p is None:
        await callback.answer("Товар не знайдено", show_alert=True)
        return

    def fmt(value, suffix=""):
        return "невідомо" if value is None else f"{value:g}{suffix}"

    lines = [
        f"<b>{p['name_cz']}</b>",
        f"Бренд: {p['brand'] or 'невідомо'}",
        f"Пачка: {fmt(p['package_size'])} {'шт' if p['measure_domain'] == 'count' else 'г'}",
        f"Ціна: {format_price(p['price_czk'])}",
        f"Категорія: {p['category'] or 'невідомо'}",
        "",
        "Харчова цінність на 100 г:",
        f"Калорії: {fmt(p['calories_per_100'], ' ккал')}",
        f"Білки: {fmt(p['protein_per_100'], ' г')}",
        f"Жири: {fmt(p['fat_per_100'], ' г')}",
        f"Вуглеводи: {fmt(p['carbs_per_100'], ' г')}",
    ]
    await callback.message.edit_text("\n".join(lines), reply_markup=keyboards.back_kb("cback"))
    await callback.answer()


@router.callback_query(F.data == "cback")
async def back_to_list(callback: CallbackQuery, state: FSMContext) -> None:
    data = await state.get_data()
    text, kb = await _render_list(state, data.get("catalog_page", 0))
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()
