from aiogram import F, Router
from aiogram.filters import Command, CommandStart
from aiogram.fsm.context import FSMContext
from aiogram.types import CallbackQuery, Message

from .. import keyboards

router = Router()

MAIN_MENU_TEXT = "Головне меню. Оберіть дію:"

HELP_TEXT = (
    "<b>NutriPlan</b>\n\n"
    "🛒 <b>Нове замовлення</b> — обрати страви на тиждень і кількість приготувань, "
    "отримати консолідований список покупок.\n"
    "📸 <b>Додати рецепт</b> — надіслати фото/скріншот рецепта, бот розпізнає інгредієнти й кроки.\n"
    "📦 <b>Моя база товарів</b> — перегляд каталогу товарів Tesco (тільки перегляд).\n"
    "📜 <b>Історія</b> — минулі замовлення, можна повторити покупку.\n"
    "📊 <b>Аналіз</b> — оцінка раціону за обрані минулі замовлення.\n\n"
    "Кнопка 🏠 Меню внизу завжди повертає в головне меню з будь-якого місця."
)


@router.message(CommandStart())
async def cmd_start(message: Message, state: FSMContext) -> None:
    await state.clear()
    await message.answer(
        "Привіт! Я NutriPlan — планую покупки в Tesco під твої рецепти.",
        reply_markup=keyboards.persistent_menu_kb(),
    )
    await message.answer(MAIN_MENU_TEXT, reply_markup=keyboards.main_menu_kb())


@router.message(Command("help"))
async def cmd_help(message: Message) -> None:
    await message.answer(HELP_TEXT, reply_markup=keyboards.main_menu_kb())


@router.message(Command("cancel"))
async def cmd_cancel(message: Message, state: FSMContext) -> None:
    await state.clear()
    await message.answer(MAIN_MENU_TEXT, reply_markup=keyboards.main_menu_kb())


@router.message(F.text == keyboards.MENU_BUTTON_TEXT)
async def show_main_menu_reply(message: Message, state: FSMContext) -> None:
    await state.clear()
    await message.answer(MAIN_MENU_TEXT, reply_markup=keyboards.main_menu_kb())


@router.callback_query(F.data == "menu:main")
async def show_main_menu_cb(callback: CallbackQuery, state: FSMContext) -> None:
    await state.clear()
    await callback.message.edit_text(MAIN_MENU_TEXT, reply_markup=keyboards.main_menu_kb())
    await callback.answer()
