# CLAUDE.md

## Build & Test

```bash
# Build (tvOS Simulator)
xcodebuild build \
  -project Bauhaus.xcodeproj \
  -scheme Bauhaus \
  -sdk appletvsimulator \
  -destination 'platform=tvOS Simulator,name=Apple TV 4K (3rd generation)' \
  CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO

# Test (builds app + extension + test bundle, then runs tests)
xcodebuild test \
  -project Bauhaus.xcodeproj \
  -scheme Bauhaus \
  -sdk appletvsimulator \
  -destination 'platform=tvOS Simulator,name=Apple TV 4K (3rd generation)' \
  CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO
```

## Architecture

MVVM with SwiftUI and `@Observable` (Swift Observation framework, tvOS 17+). Zero third-party dependencies.

- **Caching** — 200 MB `URLCache` (it only stores responses up to ~5% of its disk size, and a day's JPEG is ~5 MB) shared between `BauhausAPI` (URLSession) and `AsyncImage` (URLSession.shared). Today's reused URL uses protocol cache policy so stale responses are revalidated; dated image URLs use cache-first loading because they are immutable.
- **Skip logic** — `ArtworkViewModel.load()` avoids reloading current metadata already held in memory. Network requests otherwise rely on URLCache and the CDN's cache headers.
- **Image format** — `?format=jpeg` on all image URLs. tvOS lacks native AVIF; JPEG is universally safe.
- **History navigation** — d-pad left/right on Siri Remote navigates between days. `currentDate` drives all URLs. Past dates use `/api/YYYY-MM-DD` and `/api/YYYY-MM-DD.json` routes.
- **Days are UTC** — the backend publishes one artwork per UTC day at ~04:16 UTC. Day strings, "today" checks and history arithmetic use `BauhausAPI.utcCalendar`, never `Calendar.current`. History is anchored on `published_date` from `/api/today.json`; `date` is the artwork's own date ("ca. 1834–35"). Until that is read, the anchor is `expectedLatestDay` (04:30 UTC boundary). Nothing goes before `BauhausAPI.archiveStart` (2026-11-09, the first published day).
- **Deep links** — `ArtworkViewModel.open(day:)`: the latest published day or later opens today (before the publish, the Top Shelf "Today" tile is the previous UTC date); days before the archive are ignored.
- **Crossfade** — `FadeInAsyncImage` fades opacity 0→1 over 1.2s on `.onAppear`. Call site uses `.id` of the image URL plus `imageRevision` to force view recreation (and reset opacity) when the URL changes or a refresh finds a new day.
- **Background refresh** — `BGAppRefreshTask` registered at launch, scheduled for just after the next 04:00 UTC publish whenever the app backgrounds. Pre-fetches today's metadata and image so the cache is warm next morning. `ArtworkViewModel.refresh()` runs when the scene becomes active and reloads today's art if a new day was published.
- **Top Shelf** — `TVTopShelfContentProvider` shows the 7 published days ending at today's `published_date`, with dated image URLs, as `TVTopShelfSectionedItem`s. Each item links to `bauhaus://open?date=YYYY-MM-DD`.
- **JSON decoding** — API returns snake_case; decoded with `keyDecodingStrategy = .convertFromSnakeCase`.

## Targets

| Target | Bundle ID | Type |
|---|---|---|
| Bauhaus | `com.cascadiacollections.bauhaus-tv` | tvOS app |
| BauhausTopShelf | `com.cascadiacollections.bauhaus-tv.topshelf` | TV app extension |
| BauhausTests | `com.cascadiacollections.bauhaus-tv.tests` | Hosted unit test bundle |

## API

Backend: [bauhaus](https://github.com/cascadiacollections/bauhaus) — Python pipeline on GitHub Actions → Cloudflare R2 + Workers.

| Endpoint | Purpose |
|---|---|
| `GET /api/today?format=jpeg` | Today's image |
| `GET /api/today.json` | Today's metadata |
| `GET /api/YYYY-MM-DD?format=jpeg` | Past date image (1-year immutable cache) |
| `GET /api/YYYY-MM-DD.json` | Past date metadata |

## Key Files

| File | Purpose |
|---|---|
| `Bauhaus/BauhausApp.swift` | Entry point, URLCache config, BGTaskScheduler registration |
| `Bauhaus/ContentView.swift` | ZStack: image + gradient + metadata + d-pad navigation |
| `Bauhaus/Views/FadeInAsyncImage.swift` | Opacity-fade wrapper around AsyncImage |
| `Bauhaus/Services/BauhausAPI.swift` | Networking, URL builders for today + past dates |
| `Bauhaus/ViewModels/ArtworkViewModel.swift` | `@Observable` state, history navigation, skip logic |
| `BauhausTopShelf/TopShelfProvider.swift` | Last 7 days as TVTopShelfInsetContent |
| `BauhausTests/BauhausAPITests.swift` | URL generation for today + specific past dates |
| `BauhausTests/HistoryNavigationTests.swift` | goToPreviousDay / goToNextDay / boundary guards |

## Remote Controls

| Input | Action |
|---|---|
| Play/Pause | Toggle metadata overlay |
| D-pad left | Go to previous day |
| D-pad right | Go to next day (blocked if already on today) |
