from typing import Any, Awaitable, Callable, Dict

from aiogram import BaseMiddleware
from aiogram.types import TelegramObject

from . import config


class OwnerOnlyMiddleware(BaseMiddleware):
    """Bot is personal — only OWNER_TELEGRAM_ID gets a response (docs/SPEC.md section 1)."""

    async def __call__(
        self,
        handler: Callable[[TelegramObject, Dict[str, Any]], Awaitable[Any]],
        event: TelegramObject,
        data: Dict[str, Any],
    ) -> Any:
        user = data.get("event_from_user")
        if config.OWNER_TELEGRAM_ID and user is not None and user.id != config.OWNER_TELEGRAM_ID:
            return None
        return await handler(event, data)
