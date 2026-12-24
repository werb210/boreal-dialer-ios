# Boreal Financial TV

The sales scoreboard for an office TV (Apple TV, tvOS 17+), on TestFlight only. It pairs with BF-Server directly:
the TV shows a 6-character code, an admin types it into the portal (Settings > Screens), and the TV then shows that
screen's slides from `GET https://server.boreal.financial/api/scoreboard/tv`. TVs show broker and team names and
amounts only, never client names.

Pairing: `POST /api/scoreboard/tv/pair/start` (code + device secret), `POST /api/scoreboard/tv/pair/collect`
(waiting / expired / paired). Identity is in `Config/TV.xcconfig` (bundle `com.borealfinancial.tv`, team 76VAY7UJKJ).

Build: `cd TV && xcodegen generate`, open `BorealTV.xcodeproj`. Launch argument `-demo` shows sample data.
Upload: GitHub Actions > "Upload Apple TV build" (needs the App Store Connect app record for com.borealfinancial.tv).
