import math

from aiogram.types import (
    InlineKeyboardButton,
    InlineKeyboardMarkup,
    KeyboardButton,
    ReplyKeyboardMarkup,
)
from aiogram.utils.keyboard import InlineKeyboardBuilder

from . import config

MENU_BUTTON_TEXT = "🏠 Меню"


def persistent_menu_kb() -> ReplyKeyboardMarkup:
    return ReplyKeyboardMarkup(
        keyboard=[[KeyboardButton(text=MENU_BUTTON_TEXT)]],
        resize_keyboard=True,
    )


def main_menu_kb() -> InlineKeyboardMarkup:
    kb = InlineKeyboardBuilder()
    kb.button(text="🛒 Нове замовлення", callback_data="menu:order")
    kb.button(text="📸 Додати рецепт", callback_data="menu:add_recipe")
    kb.button(text="📦 Моя база товарів", callback_data="menu:catalog")
    kb.button(text="📜 Історія", callback_data="menu:history")
    kb.button(text="📊 Аналіз", callback_data="menu:analysis")
    kb.adjust(1)
    return kb.as_markup()


def back_kb(callback_data: str, text: str = "⬅️ Назад") -> InlineKeyboardMarkup:
    kb = InlineKeyboardBuilder()
    kb.button(text=text, callback_data=callback_data)
    return kb.as_markup()


def confirm_kb(yes_cb: str, no_cb: str, yes_text: str = "Так", no_text: str = "⬅️ Ні") -> InlineKeyboardMarkup:
    kb = InlineKeyboardBuilder()
    kb.button(text=yes_text, callback_data=yes_cb)
    kb.button(text=no_text, callback_data=no_cb)
    kb.adjust(2)
    return kb.as_markup()


def total_pages(count: int, page_size: int = config.PAGE_SIZE) -> int:
    return max(1, math.ceil(count / page_size))


def build_list_kb(
    items: list[tuple[str, str]],
    page: int,
    pages: int,
    page_prefix: str,
    extra_rows: list[list[tuple[str, str]]] | None = None,
) -> InlineKeyboardMarkup:
    kb = InlineKeyboardBuilder()
    for text, cb in items:
        kb.button(text=text, callback_data=cb)
    kb.adjust(1)

    nav_row = []
    if page > 0:
        nav_row.append(InlineKeyboardButton(text="◀️ Попередні", callback_data=f"{page_prefix}:{page - 1}"))
    if page < pages - 1:
        nav_row.append(InlineKeyboardButton(text="Наступні ▶️", callback_data=f"{page_prefix}:{page + 1}"))
    if nav_row:
        kb.row(*nav_row)

    for row in extra_rows or []:
        kb.row(*[InlineKeyboardButton(text=t, callback_data=c) for t, c in row])

    return kb.as_markup()
