# ThrottlePath

**Offline-first riding telemetry for motorcycles.** A dark, high-contrast trip
computer that records your ride from the GPS chip up — no account, no sync, no
network required. Everything lives on the phone.

Built with Flutter for Android.

---

## What it does

You hit **START**, ride, and hit **STOP**. In between, ThrottlePath keeps a
foreground service alive so tracking survives a locked screen, a pocket, and a
sleeping CPU — the failure mode that makes most phone-based trackers useless on
a bike.

### Live dashboard

- Current speed, average speed, distance and duration, updated per GPS fix.
- **Number or dial speed readout.** The dial is a half-moon with a fixed scale
  (0–120 km/h or 0–80 mph), so the same speed always sits at the same angle.
- **Four backdrops:** the live route on a map, a speed chart, an estimated lean
  dial, or off when you want telemetry without the tiles.
- Pause / resume, and hold-to-stop so a jostle can't end your ride.
- **Floating window** — live telemetry stays on screen when you switch to
  another app mid-ride (Android 8+).
- Optional 3-2-1 countdown and keep-screen-on, both off by default.

### After the ride

- A summary screen with the full stat block. Save it, name it, or discard it.
- A detail screen with the route coloured by speed, and tabs for speed, speed
  zones, smoothness, lean and elevation (the last two when the ride has the
  data for them).
- **Share card** — a rendered PNG with the route and headline stats, optionally
  over a map backdrop.
- **Exports** — GPX for a single ride, or one CSV of every ride's stats.
- Start and end **place names**, reverse-geocoded when a network happens to be
  around (and left blank when it isn't — the app never blocks on it).

### Trips

A **trip** is a multi-leg journey: ride out, stop for lunch, ride home. Each leg
is saved as its own ride, but the trip rolls them up into one total and stays
open until you finish it — and can be reopened afterwards to add another leg.
Trip stats deliberately **exclude** the time parked between legs, so a round
trip reports the time you actually spent riding.

Trips and legs are named independently, and both can be renamed.

### History

Every saved ride and trip, grouped by month with search and filters, under a
strip of this week's totals, with start→end place labels.

---

## GPS quality

Consumer GPS lies, and a bike makes it worse — vibration, tunnels, lane-splitting
between metal. The pipeline that turns raw fixes into a believable ride:

- **Raw GNSS only.** An A/B test against Android's fused provider was run on real
  rides and raw won outright; the fused variants were removed rather than left as
  dead config.
- A **Kalman filter** on position, plus outlier rejection on implausible jumps.
- **Signal-loss guards** — a long-gap re-anchor and an accuracy-reject streak that
  stop a tunnel or an underground car park from being drawn as a phantom
  straight-line kilometre.
- Distance by **Haversine**. Moving time is reported separately from total time;
  average speed is over total time, excluding pauses and GPS blackouts the bike
  travelled through.

---

## Design

Black, white and gray in both themes (dark and light). Colour is kept for data:
route speed, speed zones and trip stints. Red is reserved for stop, discard,
delete and braking. Big numerals, generous tap targets, no chrome competing with
the road. **Inter** is bundled as an asset so type renders
correctly on the first launch, offline.

Everything is stored and computed in **metric**; km/h ↔ mph converts at display
time only.

---

## Stack

| | |
|---|---|
| Framework | Flutter (Dart SDK `^3.12.2`) |
| State | Riverpod (`flutter_riverpod` 2.6.x) |
| Database | `isar_community` 3.3.2 — embedded NoSQL, the maintained fork of `isar` |
| Location | `geolocator` + `flutter_background_service` (Android foreground service, `type=location`) |
| Maps | `flutter_map` v8 (CARTO basemaps on OSM data, disk-cached) + `latlong2` |
| Charts | `fl_chart` |

Android `applicationId`: `id.co.opentrack.throttlepath`

---

## Getting started

Requires the Flutter SDK (stable) and a JDK 21 — Android Studio's bundled JBR
works:

```bash
flutter config --jdk-dir "<path to Android Studio>/jbr"
```

Then:

```bash
flutter pub get
flutter run --debug --dart-define-from-file=secrets.json   # on a connected device
```

Map tiles need a CARTO API key in a git-ignored `secrets.json` at the repo root:

```json
{"CARTO_KEY": "your-key"}
```

Without it, drop the `--dart-define-from-file` flag: the app still runs, but maps
show an "API KEY REQUIRED" watermark. The release script requires the file.

Regenerate the Isar adapters after editing a model in `lib/data/models/`:

```bash
dart run build_runner build --delete-conflicting-outputs
```

Helper scripts (PowerShell, from the repo root):

```powershell
scripts/deploy-debug.ps1     # debug build onto the connected phone
scripts/build-release.ps1    # release APK, archived with a version stamp
```

### Checks

```bash
flutter analyze
flutter test
```

---

## Layout

```
lib/
  core/        units, Haversine, Kalman filter, ride clock, track segmentation, lean
  data/        Isar models (Ride, TrackPoint, Trip), database service, ride/trip stats
  providers/   Riverpod providers — tracking, history, stats, settings, floating window
  services/    tracking engine, location source, geocoding, tiles, share, exports, prefs
  theme/       the two colour schemes
  ui/          screens, charts, gauges, the share card
test/          engine maths, GPS guards, exports, and widget / accessibility tests
docs/          design notes and the UX build plan
scripts/       debug deploy and release build
```

---

## Status

Working and in daily use on a physical Android 9 device. Android only for now —
the iOS side is scaffolded but untested.

## License

[MIT](LICENSE)
