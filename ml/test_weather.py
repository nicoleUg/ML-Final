from datetime import datetime, timedelta, timezone
import unittest
from unittest.mock import Mock, patch
from urllib.parse import parse_qs, urlsplit

from weather import TomorrowWeather, WeatherError, fetch_tomorrow


class TomorrowWeatherTest(unittest.TestCase):
    def setUp(self):
        self.now = datetime(2026, 12, 5, 3, 30, tzinfo=timezone.utc)
        self.fetch = Mock()
        self.weather = TomorrowWeather("test", fetch=self.fetch, clock=lambda: self.now)
        self.request = {"mode": "current", "latitude": -17.382, "longitude": -66.16}
        self.values = {"temperature": 8, "humidity": 78, "windSpeed": 2.5,
                       "precipitationIntensity": 0.4}

    def test_current_preserves_provider_timestamp_and_converts_units(self):
        self.fetch.return_value = {"data": {"time": "2026-12-05T03:25:00Z", "values": self.values}}
        data = self.weather.get(self.request)
        self.assertEqual(data["provider_time"], "2026-12-05T03:25:00Z")
        self.assertEqual(data["time_bolivia"], "2026-12-04T23:25:00-04:00")
        self.assertEqual((data["wind_kmh"], data["precipitation_mmh"]), (9.0, 0.4))
        self.assertEqual(self.weather.get(self.request), data)
        self.fetch.assert_called_once_with("current", -17.382, -66.16, "test")

    def test_midnight_in_bolivia_matches_exact_hour_at_both_locations(self):
        self.fetch.return_value = {"timelines": {"hourly": [
            {"time": "2026-12-05T05:00:00Z", "values": {**self.values, "temperature": 4}},
            {"time": "2026-12-05T04:00:00Z", "values": self.values},
        ]}}
        planned = {**self.request, "mode": "hourly", "at": "2026-12-05T00:00:00-04:00"}
        for latitude, longitude in [(-17.382, -66.16), (-17.9715, -67.0932)]:
            data = self.weather.get({**planned, "latitude": latitude, "longitude": longitude})
            self.assertEqual(data["temperature_c"], 8)
            self.assertEqual(data["mode"], "hourly")
            self.assertEqual(data["provider_time"], "2026-12-05T04:00:00Z")
            self.assertEqual(data["time_bolivia"], "2026-12-05T00:00:00-04:00")
        self.assertEqual(self.fetch.call_count, 2)
        with self.assertRaises(WeatherError) as missing:
            self.weather.get({**planned, "at": "2026-12-05T06:00:00Z"})
        self.assertEqual(missing.exception.code, "hour_unavailable")

    def test_stale_incomplete_and_provider_failure_remain_distinct(self):
        self.fetch.return_value = {"data": {"time": "2026-12-05T02:58:00Z", "values": self.values}}
        with self.assertRaises(WeatherError) as stale:
            self.weather.get(self.request)
        self.assertEqual(stale.exception.code, "stale_weather")
        self.fetch.return_value = {"data": {"time": "2026-12-05T03:29:00Z", "values": {"temperature": 8}}}
        with self.assertRaises(WeatherError) as incomplete:
            self.weather.get(self.request)
        self.assertEqual(incomplete.exception.code, "incomplete_weather")
        self.fetch.side_effect = WeatherError(502, "provider_unavailable", "No disponible")
        with self.assertRaises(WeatherError) as unavailable:
            self.weather.get(self.request)
        self.assertEqual(unavailable.exception.code, "provider_unavailable")

    def test_cache_never_extends_the_observation_freshness(self):
        self.fetch.return_value = {"data": {"time": "2026-12-05T03:01:00Z", "values": self.values}}
        self.weather.get(self.request)
        self.now += timedelta(minutes=2)
        with self.assertRaises(WeatherError) as stale:
            self.weather.get(self.request)
        self.assertEqual(stale.exception.code, "stale_weather")

    def test_provider_requests_use_metric_coordinates_and_the_correct_endpoint(self):
        with patch("weather.build_opener") as opener, patch("weather.json.load", return_value={}):
            for mode, suffix in (("current", "realtime"), ("hourly", "forecast")):
                self.assertEqual(fetch_tomorrow(mode, -17.382, -66.16, "test"), {})
                request = opener.return_value.open.call_args.args[0]
                url = urlsplit(request.full_url)
                query = parse_qs(url.query)
                self.assertEqual(url.path, f"/v4/weather/{suffix}")
                self.assertEqual(query["location"], ["-17.382,-66.16"])
                self.assertEqual(query["units"], ["metric"])
                self.assertEqual(query.get("timesteps"), ["1h"] if mode == "hourly" else None)


if __name__ == "__main__":
    unittest.main()
