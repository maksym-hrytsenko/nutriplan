import asyncio
import logging

from aiogram import Bot, Dispatcher
from aiogram.client.default import DefaultBotProperties
from aiogram.enums import ParseMode
from aiogram.fsm.storage.memory import MemoryStorage

from . import config, db
from .handlers import analysis, catalog, history, order, recipes, start
from .middlewares import OwnerOnlyMiddleware


async def main() -> None:
    logging.basicConfig(level=logging.INFO)

    if not config.BOT_TOKEN:
        raise SystemExit("BOT_TOKEN не задано. Скопіюйте .env.example у .env і заповніть значення.")

    db.init_db()

    bot = Bot(token=config.BOT_TOKEN, default=DefaultBotProperties(parse_mode=ParseMode.HTML))
    dp = Dispatcher(storage=MemoryStorage())

    dp.message.middleware(OwnerOnlyMiddleware())
    dp.callback_query.middleware(OwnerOnlyMiddleware())

    dp.include_router(start.router)
    dp.include_router(order.router)
    dp.include_router(recipes.router)
    dp.include_router(catalog.router)
    dp.include_router(history.router)
    dp.include_router(analysis.router)

    await bot.delete_webhook(drop_pending_updates=True)
    await dp.start_polling(bot)


if __name__ == "__main__":
    asyncio.run(main())
