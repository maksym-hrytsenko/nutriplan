import base64
import json
import re

import aiohttp

from . import config

ANTHROPIC_URL = "https://api.anthropic.com/v1/messages"
ANTHROPIC_VERSION = "2023-06-01"


class LLMError(Exception):
    pass


def _headers() -> dict:
    return {
        "x-api-key": config.ANTHROPIC_API_KEY,
        "anthropic-version": ANTHROPIC_VERSION,
        "content-type": "application/json",
    }


def _build_catalog_context(products) -> str:
    lines = [
        f"id={p['id']}; name_cz={p['name_cz']}; brand={p['brand'] or '-'}; "
        f"domain={p['measure_domain']}; package_size={p['package_size']}"
        for p in products
    ]
    return "\n".join(lines) if lines else "(каталог порожній)"


RECIPE_SYSTEM_PROMPT = """Ти розпізнаєш рецепт зі скріншоту/фото і структуруєш його в JSON.
Тобі надано повний каталог товарів (id, назва чеською, бренд, домен виміру, розмір пачки).
Завдання:
1. Витягни назву страви (title) і кроки приготування (instructions) з фото.
2. Витягни список інгредієнтів. Для кожного інгредієнта визнач кількість (quantity) і одиницю
   виміру як вона написана в рецепті (unit_note).
3. Для кожного інгредієнта знайди найближчий товар у наданому каталозі за змістом назви.
   Точність не критична — головне, щоб товар був реальною чеською назвою з каталогу.
   Кількість (quantity) обов'язково перерахуй у базову одиницю ЗНАЙДЕНОГО товару:
   грами, якщо domain=weight; штуки, якщо domain=count.
   Якщо розумного відповідника в каталозі немає — постав product_id: null і залиш quantity
   в одиницях, у яких вона зустрілась у рецепті.
4. Якщо на фото взагалі немає розпізнаваного рецепта (нечитабельне фото, не рецепт) —
   поверни {"title": null, "instructions": null, "ingredients": []}.

Поверни ВИКЛЮЧНО JSON без жодного тексту навколо, у форматі:
{"title": "...", "instructions": "...", "ingredients": [
  {"name_raw": "...", "quantity": 300, "unit_note": "g", "product_id": 12}
]}
"""


async def recognize_recipe(image_bytes: bytes, media_type: str, products) -> dict:
    catalog_text = _build_catalog_context(products)
    image_b64 = base64.b64encode(image_bytes).decode("ascii")
    payload = {
        "model": config.ANTHROPIC_MODEL,
        "max_tokens": 2000,
        "system": RECIPE_SYSTEM_PROMPT,
        "messages": [
            {
                "role": "user",
                "content": [
                    {"type": "text", "text": f"Каталог товарів:\n{catalog_text}"},
                    {
                        "type": "image",
                        "source": {"type": "base64", "media_type": media_type, "data": image_b64},
                    },
                    {"type": "text", "text": "Розпізнай рецепт з фото і поверни JSON за інструкцією."},
                ],
            }
        ],
    }
    text = await _call_anthropic(payload)
    return _parse_json_response(text)


DIET_RATING_SYSTEM_PROMPT = """Оцінюй продукти/страви за такою системою (не Nutri-Score і не інші готові рейтинги):
Формат відповіді:
Назва продукту (короткий опис/варіант, від чого залежить оцінка)
Q: XX/100 (якість продукту — [рівень])
S: X/10 (насичення — [рівень])
R: X/10 (ризик при регулярному вживанні — [рівень])
Порція: ... (реалістична, в грамах або штуках)
F1-F5: [значення] ([що означає])
Підсумок простими словами: 2-3 речення — чи можна їсти часто, наскільки насичує, чи є ризики.
Рекомендація: коротко, як саме вживати.
Коментар:
Абзац на 4-7 речень: головні переваги, головні недоліки, на що звернути увагу, від чого найбільше залежить оцінка.
Вердикт:
🟢 Відмінний продукт / 🟢 Хороший продукт / 🟡 Нормальний продукт / 🟠 Спірний продукт / 🔴 Небажаний продукт.
Шкали:
Q (0-100) — якість: 90-100 відмінно, 75-89 добре, 60-74 нормально, 40-59 спірно, 20-39 небажано, 0-19 дуже небажано. Враховує ступінь обробки, білок, клітковину, вітаміни, мінерали, якість жирів, доданий цукор, сіль, калорійність.
S (0-10) — насичення: 10 дуже ситний, 8-9 добре насичує, 5-7 середньо, 2-4 слабко, 0-1 майже не насичує.
R (0-10) — ризик: 0-1 практично відсутній, 2-3 низький, 4-5 помірний, 6-7 високий, 8-10 дуже високий. Враховує алкоголь, трансжири, надлишок солі/цукру, ступінь обробки.
F — частота: F5 щодня, F4 кілька разів на тиждень, F3 1-2 рази на тиждень, F2 кілька разів на місяць, F1 краще уникати.
Правила:
- Оцінюй саме той варіант продукту/страви, що показано чи описано.
- Якщо оцінка сильно залежить від виробника/рецепту — обов'язково зазнач це.
- Якщо інформації мало — обережна оцінка + зазначити обмежену точність.
- Без довгих вступів, без моралізаторства, лаконічно, завжди однаковий формат.
- Обов'язково додавати пояснення в дужках після Q/S/R і "Підсумок простими словами" звичайною мовою.

Тут оцінюється не один товар, а сукупний раціон за обраний період. Замість "Назва продукту"
використай короткий опис вибірки (наприклад: "Раціон за 2 замовлення (18.09, 21.09), 4 страви").
Решту полів рахуй по агрегованих харчових даних усього раціону за період, а не по одному товару.
Виведи ТІЛЬКИ відповідь за форматом вище, без жодного вступного чи супровідного тексту.
"""


async def rate_diet(summary_text: str) -> str:
    payload = {
        "model": config.ANTHROPIC_MODEL,
        "max_tokens": 1200,
        "system": DIET_RATING_SYSTEM_PROMPT,
        "messages": [{"role": "user", "content": summary_text}],
    }
    return await _call_anthropic(payload)


async def _call_anthropic(payload: dict) -> str:
    if not config.ANTHROPIC_API_KEY:
        raise LLMError("ANTHROPIC_API_KEY не налаштовано")
    try:
        async with aiohttp.ClientSession() as session:
            async with session.post(ANTHROPIC_URL, json=payload, headers=_headers()) as resp:
                try:
                    data = await resp.json()
                except (aiohttp.ContentTypeError, json.JSONDecodeError) as exc:
                    raise LLMError(f"Некоректна відповідь від Anthropic API: {exc}") from exc
                if resp.status != 200:
                    message = data.get("error", {}).get("message", str(data))
                    raise LLMError(f"Anthropic API error {resp.status}: {message}")
    except aiohttp.ClientError as exc:
        raise LLMError(f"Мережева помилка звернення до Anthropic API: {exc}") from exc
    except TimeoutError as exc:
        raise LLMError("Тайм-аут звернення до Anthropic API") from exc

    parts = data.get("content", [])
    text = "".join(p.get("text", "") for p in parts if p.get("type") == "text")
    if not text:
        raise LLMError("Порожня відповідь від LLM")
    return text


def _parse_json_response(text: str) -> dict:
    cleaned = text.strip()
    if cleaned.startswith("```"):
        cleaned = re.sub(r"^```[a-zA-Z]*\n?", "", cleaned)
        cleaned = re.sub(r"\n?```$", "", cleaned)
    try:
        return json.loads(cleaned)
    except json.JSONDecodeError as exc:
        raise LLMError(f"Не вдалося розпарсити відповідь LLM як JSON: {exc}") from exc
