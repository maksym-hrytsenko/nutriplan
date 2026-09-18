from aiogram.fsm.state import State, StatesGroup


class OrderStates(StatesGroup):
    picking = State()
    choosing_count = State()


class RecipeAddStates(StatesGroup):
    waiting_photo = State()


class CatalogStates(StatesGroup):
    waiting_query = State()
