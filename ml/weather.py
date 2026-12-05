"""Tomorrow.io weather for the app. The API key stays in the backend."""
from collections import OrderedDict
from datetime import datetime, timedelta, timezone
import json
import math
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import HTTPRedirectHandler, Request, build_opener
from zoneinfo import ZoneInfo

UTC = timezone.utc
BOLIVIA = ZoneInfo("America/La_Paz")
PROVIDER = "https://api.tomorrow.io/v4/weather"
CURRENT_MAX_AGE = timedelta(minutes=30)
FORECAST_HORIZON = timedelta(hours=120)


class WeatherError(Exception):
    def __init__(self, status, code, message):
        super().__init__(message)
        self.status = status
        self.code = code

    def payload(self):
        return {"error": str(self), "code": self.code}


class NoRedirects(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def fetch_tomorrow(kind, latitude, longitude, key):
    route = "realtime" if kind == "current" else "forecast"
    params = {"location": f"{latitude},{longitude}", "units": "metric", "apikey": key}
    if kind == "hourly":
        params["timesteps"] = "1h"
    request = Request(f"{PROVIDER}/{route}?{urlencode(params)}", headers={"Accept": "application/json"})
    try:
        with build_opener(NoRedirects()).open(request, timeout=9) as response:
            return json.load(response)
    except HTTPError as error:
        status = error.code
        error.close()
        if status == 429:
            raise WeatherError(503, "provider_quota", "El proveedor de clima alcanzó su límite. Reintenta más tarde.") from None
        if status in (401, 403):
            raise WeatherError(503, "provider_access", "El servicio meteorológico requiere revisar su configuración.") from None
        raise WeatherError(502, "provider_unavailable", "Tomorrow.io no pudo entregar el clima. Reintenta.") from None
    except (URLError, TimeoutError, OSError, ValueError):
        raise WeatherError(502, "provider_unavailable", "Tomorrow.io no respondió con datos válidos. Reintenta.") from None


def utc_timestamp(raw):
    timestamp = datetime.fromisoformat(raw)
    if timestamp.tzinfo is None:
        raise ValueError("Missing timezone")
    return timestamp.astimezone(UTC)


def metric(values, key, low=None, high=None):
    value = values[key]
    if (type(value) not in (int, float) or not math.isfinite(value)
            or (low is not None and value < low) or (high is not None and value > high)):
        raise ValueError(key)
    return value


class TomorrowWeather:
    def __init__(self, key, fetch=fetch_tomorrow, clock=lambda: datetime.now(UTC)):
        self.key = key
        self.fetch = fetch
        self.clock = clock
        self.cache = OrderedDict()

    def get(self, request):
        kind = request.get("mode")
        latitude, longitude = request.get("latitude"), request.get("longitude")
        if (kind not in ("current", "hourly") or type(latitude) not in (int, float)
                or type(longitude) not in (int, float)
                or not -90 <= latitude <= 90 or not -180 <= longitude <= 180):
            raise WeatherError(422, "invalid_request", "Indica una ubicación y un modo de clima válidos.")
        now = self.clock()
        target = None
        if kind == "hourly":
            try:
                target = utc_timestamp(request.get("at"))
            except (TypeError, ValueError, OverflowError):
                raise WeatherError(422, "invalid_hour", "Selecciona una fecha y hora válidas.") from None
            if target.minute or target.second or target.microsecond or not now < target <= now + FORECAST_HORIZON:
                raise WeatherError(422, "invalid_hour", "Elige una hora futura en punto dentro de los próximos cinco días.")
        if not self.key:
            raise WeatherError(503, "weather_not_configured", "El servicio meteorológico todavía no está configurado.")
        # Forecast timelines are reusable for different requested hours in the same location.
        cache_key = (kind, float(latitude), float(longitude))
        cached = self.cache.get(cache_key)
        if cached is not None and now < cached[0]:
            payload = cached[1]
            self.cache.move_to_end(cache_key)
        else:
            self.cache.pop(cache_key, None)
            payload = self.fetch(kind, latitude, longitude, self.key)
        try:
            if kind == "current":
                entry = payload["data"]
                observed = utc_timestamp(entry["time"])
                if now - observed > CURRENT_MAX_AGE or observed - now > timedelta(minutes=5):
                    raise WeatherError(502, "stale_weather", "El dato actual de esta ubicación está vencido o fuera de hora. Reintenta.")
            else:
                entry = next((item for item in payload["timelines"]["hourly"]
                              if utc_timestamp(item["time"]) == target), None)
                if entry is None:
                    raise WeatherError(502, "hour_unavailable", "Tomorrow.io no entregó un pronóstico para esa hora. Reintenta.")
                observed = target
            values = entry["values"]
            if "precipitationIntensity" in values:
                precipitation = metric(values, "precipitationIntensity", 0)
            else:
                precipitation = metric(values, "rainIntensity", 0) + sum(
                    metric(values, field, 0) for field in
                    ("snowIntensity", "freezingRainIntensity", "sleetIntensity") if field in values
                )
            result = {
                "mode": kind, "source": "Tomorrow.io", "provider_time": entry["time"],
                "time_bolivia": observed.astimezone(BOLIVIA).isoformat(),
                "temperature_c": metric(values, "temperature"),
                "humidity_pct": metric(values, "humidity", 0, 100),
                "wind_kmh": round(metric(values, "windSpeed", 0) * 3.6, 2),
                "precipitation_mmh": precipitation,
            }
        except (KeyError, TypeError, ValueError, OverflowError):
            self.cache.pop(cache_key, None)
            raise WeatherError(502, "incomplete_weather", "Tomorrow.io devolvió datos meteorológicos incompletos. Reintenta.") from None
        except WeatherError:
            self.cache.pop(cache_key, None)
            raise
        if cache_key not in self.cache:
            until = now + timedelta(minutes=2 if kind == "current" else 10)
            if kind == "current":
                until = min(until, observed + CURRENT_MAX_AGE)
            self.cache[cache_key] = (until, payload)
            if len(self.cache) > 128:
                self.cache.popitem(last=False)
        return result
