from datetime import datetime


def format_date(iso_str: str) -> str:
    try:
        dt = datetime.strptime(iso_str, "%Y-%m-%d %H:%M:%S")
    except ValueError:
        return iso_str
    return dt.strftime("%d.%m.%Y %H:%M")


def format_quantity(qty: float, domain: str) -> str:
    if domain == "count":
        return f"{int(round(qty))} шт"
    if qty >= 1000:
        return f"{qty / 1000:g} кг"
    return f"{qty:g} г"


def format_price(value: float | None) -> str:
    if value is None:
        return "ціна невідома"
    return f"{value:.0f} Kč"
