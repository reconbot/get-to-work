# 8. Forecasts from the National Weather Service

**Status:** accepted

The app answers one weather question: is it raining, or will it rain later today? It has to answer with no connection (ADR 0004), so it keeps the last Forecast.

WeatherKit was the plan. Its [license](https://developer.apple.com/tw/support/terms/apple-developer-program-license-agreement/) (Attachment 8, 1.6) bars storing its data "other than on a temporary and limited basis solely to improve the performance of the WeatherKit APIs", which doesn't cover a forecast kept for a day without signal. It also needs an entitlement, and Apple's mark beside the data. The [National Weather Service API](https://www.weather.gov/documentation/services-web-api) is free to use for any purpose, with no key.

Consequences:

- Its hourly forecast reaches about six days, so a saved one lasts that long. The app shows its age after two hours, and says so when it runs out.
- "Raining now" is a Report from one of the three nearest weather stations, mostly airports, up to 80 minutes old. They can be 20 km away and miss a shower. With none, the app goes by the forecast for this hour and says "likely".
- There is no minute-by-minute rain.
- It covers only the United States, as Metro-North does.
- The app asks about Stations, never a home or work address.
- It asks each client to name itself, and says a key may replace that one day. `NationalWeather` is the only code that knows whose forecast it is.
