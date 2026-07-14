# "Read Later" & Article Summarizer

Kotlin/Ktor REST backend (Jsoup scraping + heuristic summarizer) + Flutter
frontend. See inline code comments for a guided tour of Kotlin coroutines vs.
Dart async/await.

## Run the backend

```bash
cd backend
./gradlew run
```

Server starts on `http://localhost:8081`. `POST /summarize` with JSON body
`{"url": "https://example.com/article"}`.

> No Gradle wrapper is committed here — run `gradle wrapper` once inside
> `backend/` (with any local Gradle install) to generate `gradlew` /
> `gradlew.bat`, or open the folder directly in IntelliJ IDEA, which will
> offer to do this for you automatically.

## Run the frontend

```bash
cd frontend
flutter pub get
flutter run
```

Update the `_baseUrl` constant in `lib/main.dart` if you're running on a
physical device (use your machine's LAN IP instead of `10.0.2.2`).

## Hardening notes

This template includes a few reliability fixes beyond the minimal demo:

- **Backend**: URL validation before any network call (rejects blank,
  malformed, or non-http(s) URLs with a clear 400 instead of a slow
  timeout/500), a 2 MB cap on scraped page size, `og:title` preferred over
  the raw `<title>` tag, real SLF4J logging, and a `/health` endpoint.
- **Frontend**: saved articles now **persist across app restarts** via
  `shared_preferences` (previously they lived only in memory and vanished
  on relaunch), a 12s request timeout so a hung backend can't leave the
  spinner stuck forever, client-side URL validation before hitting the
  network, and server error messages are surfaced directly instead of a
  generic status code.

Kept local-only (not addressed, since these only matter once deployed):
CORS still allows any origin, there's no auth, and there's no SSRF guard on
the scraped URL (fine when only you can reach this server).
