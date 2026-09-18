from aiogram import F, Router
from aiogram.fsm.context import FSMContext
from aiogram.types import CallbackQuery

from .. import calc, config, db, keyboards, llm
from ..formatting import format_date

router = Router()


async def render_select_screen(state: FSMContext) -> tuple[str, object]:
    data = await state.get_data()
    selected = set(data.get("analysis_selected", []))
    page = data.get("analysis_page", 0)

    count = db.count_orders()
    if count == 0:
        text = "Замовлень ще немає."
        kb = keyboards.build_list_kb(
            [], 0, 1, "noop",
            extra_rows=[[("🛒 Створити нове замовлення", "menu:order")], [("⬅️ Назад", "menu:main")]],
        )
        return text, kb

    pages = keyboards.total_pages(count)
    page = max(0, min(page, pages - 1))
    await state.update_data(analysis_page=page)
    orders = db.list_orders(page, config.PAGE_SIZE)

    items = []
    for o in orders:
        mark = "✅" if o["id"] in selected else "⬜"
        items.append((f"{mark} {format_date(o['created_at'])} — {o['summary'] or '(без страв)'}", f"atoggle:{o['id']}"))

    extra_rows = []
    if selected:
        extra_rows.append([(f"✅ Аналізувати обрані ({len(selected)})", "arun")])
    extra_rows.append([("⬅️ Назад", "menu:main")])

    kb = keyboards.build_list_kb(items, page, pages, "apg", extra_rows=extra_rows)
    return f"Оберіть замовлення для аналізу — стор. {page + 1}/{pages}:", kb


async def _rate_with_retry(summary_text: str) -> str:
    last_err: llm.LLMError | None = None
    for _ in range(2):
        try:
            return await llm.rate_diet(summary_text)
        except llm.LLMError as exc:
            last_err = exc
    assert last_err is not None
    raise last_err


def _build_summary_text(agg: dict) -> str:
    totals = agg["totals"]
    dates = ", ".join(d.split(" ")[0] for d in agg["dates"]) or "-"
    lines = [
        f"Період: {agg['order_count']} замовлень (дати: {dates}), страв: {agg['dish_count']}.",
        f"Сумарно за період: {totals['calories']:.0f} ккал, білки {totals['protein']:.0f} г, "
        f"жири {totals['fat']:.0f} г, вуглеводи {totals['carbs']:.0f} г.",
    ]
    if agg["missing_count"]:
        lines.append(f"Увага: дані неповні для {agg['missing_count']} позицій, оцінка приблизна.")
    lines.append("Оціни цей раціон за системою вище.")
    return "\n".join(lines)


@router.callback_query(F.data == "menu:analysis")
async def open_analysis(callback: CallbackQuery, state: FSMContext) -> None:
    await state.update_data(analysis_selected=[], analysis_page=0)
    text, kb = await render_select_screen(state)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data.startswith("apg:"))
async def paginate_analysis(callback: CallbackQuery, state: FSMContext) -> None:
    await state.update_data(analysis_page=int(callback.data.split(":")[1]))
    text, kb = await render_select_screen(state)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data.startswith("atoggle:"))
async def toggle_order(callback: CallbackQuery, state: FSMContext) -> None:
    order_id = int(callback.data.split(":")[1])
    data = await state.get_data()
    selected = set(data.get("analysis_selected", []))
    selected.symmetric_difference_update({order_id})
    await state.update_data(analysis_selected=list(selected))
    text, kb = await render_select_screen(state)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data == "areset")
async def reset_analysis(callback: CallbackQuery, state: FSMContext) -> None:
    await state.update_data(analysis_selected=[])
    text, kb = await render_select_screen(state)
    await callback.message.edit_text(text, reply_markup=kb)
    await callback.answer()


@router.callback_query(F.data == "arun")
async def run_analysis(callback: CallbackQuery, state: FSMContext) -> None:
    data = await state.get_data()
    selected = data.get("analysis_selected", [])
    if not selected:
        await callback.answer("Оберіть хоча б одне замовлення", show_alert=True)
        return

    await callback.answer()
    await callback.message.edit_text("Аналізую раціон…")

    agg = calc.aggregate_nutrition(selected)
    summary_text = _build_summary_text(agg)

    try:
        rating = await _rate_with_retry(summary_text)
    except llm.LLMError:
        await callback.message.edit_text(
            "Не вдалося отримати оцінку, спробуйте ще раз.",
            reply_markup=keyboards.build_list_kb(
                [], 0, 1, "noop", extra_rows=[[("🔄 Спробувати ще раз", "arun")], [("⬅️ Назад", "areset")]]
            ),
        )
        return

    kb = keyboards.build_list_kb([], 0, 1, "noop", extra_rows=[[("⬅️ Назад", "areset")]])
    await callback.message.edit_text(rating, reply_markup=kb)
