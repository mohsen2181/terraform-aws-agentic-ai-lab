import json
from urllib.request import urlopen, Request
from urllib.parse import urlparse
from decimal import Decimal
FLIGHTS = {"seattle":["Delta","Alaska"],"atlanta":["Delta","Spirit"],"new york":["United","JetBlue"]}
COORDS = {"seattle":"47.6061,-122.3328","atlanta":"33.749,-84.388","new york":"40.7128,-74.006"}
def flight_search(city: str) -> dict:
    """Return simulated airline options for a supported US city."""
    return {"simulated":True,"airlines":FLIGHTS.get(city.strip().lower(),[])}
def calculate_budget(budget: float, flights: float, accommodation: float, activities: float=0, hotel_nights: int=1) -> dict:
    """Calculate USD budget. accommodation is the nightly hotel rate when hotel_nights is supplied; otherwise it is the total accommodation cost. Always pass the explicit number of nights for nightly rates."""
    values = [Decimal(str(x)) for x in (budget,flights,accommodation,activities)]
    if any(not x.is_finite() or x < 0 or x > 1000000 for x in values):
        raise ValueError("Invalid amount")
    if type(hotel_nights) is not int or not 1 <= hotel_nights <= 365:
        raise ValueError("Invalid hotel nights")
    hotel = values[2] * hotel_nights
    expenses = values[1] + hotel + values[3]
    return {"hotel_total_usd": str(hotel), "total_expenses_usd": str(expenses), "remaining_usd": str(values[0]-expenses)}
def _get(url):
    parsed=urlparse(url)
    if parsed.scheme != "https" or parsed.hostname != "api.weather.gov":
        raise ValueError("Unsupported weather endpoint")
    with urlopen(Request(url,headers={"User-Agent":"AgenticAILab/1.0","Accept":"application/geo+json"}),timeout=8) as r:
        return json.load(r)
def get_weather(city: str) -> dict:
    """Retrieve US National Weather Service forecast for a supported city."""
    coords=COORDS.get(city.strip().lower())
    if not coords: return {"error":"Unsupported city"}
    try:
        point=_get("https://api.weather.gov/points/"+coords)
        forecast=_get(point["properties"]["forecast"])
        return {"source":"NWS","periods":[{k:x[k] for k in ("name","temperature","temperatureUnit","shortForecast")} for x in forecast["properties"]["periods"][:10]]}
    except (OSError,ValueError,KeyError) as e:
        return {"error":"Weather service unavailable"}
