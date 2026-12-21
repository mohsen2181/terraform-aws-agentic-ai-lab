import json
from decimal import Decimal
from urllib.parse import urlparse
from urllib.request import Request, urlopen

FLIGHTS = {
    "seattle": ["Delta", "Alaska"],
    "atlanta": ["Delta", "Spirit"],
    "new york": ["United", "JetBlue"],
}
COORDS = {
    "seattle": "47.6061,-122.3328",
    "atlanta": "33.749,-84.388",
    "new york": "40.7128,-74.006",
}


def flight_search(city: str) -> dict:
    """ONLY call this tool when the user explicitly asks for airlines or flight options. Return simulated airline names for Seattle, Atlanta, or New York."""
    return {"simulated": True, "airlines": FLIGHTS.get(city.strip().lower(), [])}


def calculate_budget(
    budget: float,
    flights: float = 0,
    accommodation: float = 0,
    activities: float = 0,
    hotel_nights: int = 1,
    hotel_nightly_rate: float | None = None,
) -> dict:
    """Calculate remaining USD travel budget deterministically.
    Leave flights=0 if flights are not specified yet (never invent $1).
    When given a per-night hotel rate (e.g. $180/night for 3 nights), pass hotel_nightly_rate=180 and hotel_nights=3 (leave accommodation=0).
    When given only a total hotel cost, pass accommodation=<total> and hotel_nights=1.
    Never multiply the nightly rate yourself before calling this tool.
    """
    rate_or_total = hotel_nightly_rate if hotel_nightly_rate is not None else accommodation
    values = [Decimal(str(x)) for x in (budget, flights, rate_or_total, activities)]
    if any(not x.is_finite() or x < 0 or x > 1000000 for x in values):
        raise ValueError("Invalid amount")
    if type(hotel_nights) is not int or not 1 <= hotel_nights <= 365:
        raise ValueError("Invalid hotel nights")

    hotel = values[2] * hotel_nights
    expenses = values[1] + hotel + values[3]
    return {
        "hotel_total_usd": str(hotel),
        "total_expenses_usd": str(expenses),
        "remaining_usd": str(values[0] - expenses),
    }


def _get(url):
    parsed = urlparse(url)
    if parsed.scheme != "https" or parsed.hostname != "api.weather.gov":
        raise ValueError("Unsupported weather endpoint")
    with urlopen(
        Request(
            url,
            headers={
                "User-Agent": "AgenticAILab/1.0",
                "Accept": "application/geo+json",
            },
        ),
        timeout=8,
    ) as r:
        return json.load(r)


def get_weather(city: str) -> dict:
    """ONLY call this tool when the user explicitly asks for weather or a forecast. Retrieve US National Weather Service forecast for Seattle, Atlanta, or New York."""
    coords = COORDS.get(city.strip().lower())
    if not coords:
        return {"error": "Unsupported city"}
    try:
        point = _get("https://api.weather.gov/points/" + coords)
        forecast = _get(point["properties"]["forecast"])
        return {
            "source": "NWS",
            "periods": [
                {
                    k: x[k]
                    for k in ("name", "temperature", "temperatureUnit", "shortForecast")
                }
                for x in forecast["properties"]["periods"][:10]
            ],
        }
    except (OSError, ValueError, KeyError):
        return {"error": "Weather service unavailable"}
