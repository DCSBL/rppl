# Parks

The Parks tab lists cable parks (nearby or most visited; the Favourites filter narrows to starred parks) with a detail screen per park. Each park is one YAML file, written as native block-style YAML (no JSON-like `{ }` or `[ ]`).

## Data sources and rules

- Park data is collected **by hand** by the developer or community from the park's own site or by visiting. Do not import or bulk-copy data from other cable-park apps or directories.
- When an AI agent does this collection, follow the [`park-data-collection`](../.claude/skills/park-data-collection/SKILL.md) skill: official domain only (never aggregators or other wakeboard apps), never guess a vague/uncertain field (omit instead), and list the source URL(s) + fetch date in the PR description so a reviewer can verify before merging (not in the file, see [Keeping a park file tidy](#keeping-a-park-file-tidy)).
- To cover a whole country, use the [`cablepark-country-scan`](../.claude/skills/cablepark-country-scan/SKILL.md) skill: it finds the parks with your own searches (no overview pages), then runs `park-data-collection` per park.
- Free-text `description` fields (park, cable, `opening.note`) follow [Docs/ParkDescriptions.md](ParkDescriptions.md): no em-dash, direct language, no hype words.
- Bundled parks live in `RpplCore/Sources/RpplCore/Resources/Parks/*.yaml`.
- User files in `<App Group>/Parks/*.yaml` (fallback `Documents/Parks/`) override bundled parks with the same `id`. Invalid files are skipped and logged.
- YAML stays the source of truth. The in-app editor writes the same format.

### In-app editor

- Parks tab `+` creates a park; park detail `…` menu → Edit changes one. `AppSettingsKey.parkEditorEnabled` (default on) hides the editor entry points.
- A **new park** is walked through page by page (welcome, basics, contact and links, about, cables, opening times, prices, review). An **existing park** opens a list of the same pages to jump between. Only name and location are needed to save; empty pages are left out. The time zone sits under "Advanced"; `author`, `from`/`until` and `exceptions` are kept when saving but not edited in the app.
- **Drafts:** every change is written to `<App Group>/ParkDrafts/<id>.json` (`ParkEditDraft`, `ParkDraftStore`), also when the app goes to the background. A draft may be incomplete (no name, no location, half-filled lists). Drafts show on top of the Parks list; closing with unsaved changes asks: save as draft, discard, or keep editing. Saving the park deletes the draft.
- **Lists** (facilities, cables, hours, blocks, prices, links, dates) always end in an empty row. Typing in it makes it a real row and a new empty one appears; a real row left empty when the keyboard goes away is removed; swipe deletes (cables, hours, blocks, prices and links ask first).
- **Text** typed in the editor is cleaned by `ParkText`: control characters, bidi overrides and private-use code points go, any script, RTL and emoji stay, each field has a length limit. Description and notes accept light markdown (italic, bold, lists); headings and HTML tags are stripped. Markdown is stored as typed and not rendered yet.
- **Location** is set on a map with a crosshair; the time zone follows the location (MapKit) until picked by hand. Cables are traced the same way; the shape question (full size or 2.0) is only asked when the cable has none yet, and the direction of a loop follows the traced order.
- **Opening times:** months and days are switch lists (`ParkDaySelection` stores the shortest selector). Block ids are assigned by the editor and `numbered` is not shown. **No rules or blocks filled in means unknown**, not closed (`ParkOpening.isScheduleKnown`).
- **Prices:** a name plus amount rows (currency menu, number, a "per" menu with an "Other" free text, a note). Similar prices are one name with several amounts.
- **Links:** Booking, Instagram, Facebook, YouTube (picked from the address) or a custom name; one link per name, a repeated name replaces the first. Shown on the contact page.
- **Fill in from a source** (debug toggle "Park import", needs Apple Intelligence, runs on the phone) reads a website or screenshot and proposes values to accept. Applying suggestions stores the pages that gave something in `sources`. Opening it for an existing park rescans `opening.source_url`, `sources` and `website` by itself, follows links to the pages still missing (also the pages of the site's `sitemap.xml`, before it tries usual addresses like `/openingstijden`), and proposes only what differs from the park file, so refreshed opening hours need no links typed in. Opening hours are read in this order: schema.org `openingHours`/`openingHoursSpecification` in the page (`application/ld+json`), then the text parser (`ParkOpeningReader`, Dutch, German, English), then, only when both found nothing, the on-device model reads the hours text. Code turns the model's answer into rules and every time must stand in the page text; otherwise the suggestion is shown but off.
- Saved files are marked **Custom** (only a user file) or **Edited** (user file overriding a bundled park). A user file always wins over bundled data.
- An override stores `based_on_updated_at`, the bundled `updated_at` it was edited from, and `based_on_revision`, the bundled `history.count` at that point (catches a same-day bundled content change that `updated_at`'s day granularity can't). When the app later ships a newer `updated_at` or a longer `history`, the park shows **Update available** and asks: keep my version (bumps both) or use the app version (deletes the override). Always add a `history` entry when editing a bundled park file, even without changing `updated_at`, so existing overrides pick up the fix.
- `author` credits whoever wrote or maintains the file (shown as "Credits" in the detail footer). Rppl is the default credit and is not shown, so bundled files leave `author` out.
- Share exports `<id>.yaml` through the share sheet. "Send to Rppl" opens a mail to rppl@dcsbl.nl with the YAML attached (falls back to the share sheet when Mail is not set up).
- Debug screen (hold the logo on About): "No cable geo filter" adds a filter pill for parks without traced cable coordinates, and "Share all park info" shares `rppl-all-parks.zip` with one `<id>.yaml` per park as the app uses it, including edited and custom parks.

### Keeping a park file tidy

`scripts/validate_parks.py` enforces these in CI ([Docs/DevWorkflow.md](DevWorkflow.md#validate-parks-linux)).

- **Native YAML, block style only.** Write mappings and lists out with indentation, never as JSON-like `{ lat: 52.0, lon: 5.0 }` or `[nl, en]`. `python3 scripts/format_parks.py <file>` rewrites a file in place (comments, quoting and block text stay as they are; `--check` only reports) and the validator fails on flow style. The in-app editor and Share already write block style.
- **Comments** only where they stop a reader from getting something wrong: an approximate pin, a water station far away, a direction that did not come from the park's site. At most 3 lines in a row, no URLs, no restating the schema. Sources go in the PR description and the `history` entry.
- **Leave out what the app ignores or hides:** `author: Rppl` (the default credit is not shown), `numbered` without `slots`, `hours_unknown`, and a rule `label` that only repeats its month ("September"; the month is already the heading).
- **A price name appears once**, with one option per amount (audience, season, gear, duration). **One link per kind.**
- **No em-dash or en-dash** anywhere, and no spaced hyphen used as a dash in `description` or `note` text. A range keeps a plain hyphen (`14:00-20:00`, `18 July-30 August`).
- **Past opening dates** (`dates`, `from`, `until`, exceptions) are accepted by the validator. Remove them when you tidy a file.
- **Tidying** without new information keeps `updated_at` (it is shown as "Last updated" and reads as freshness) but still adds a `history` entry, which is what makes overrides show "Update available".

### Short name

`short_name` is the park name without the place or the business type ("Watersportverhuurbedrijf", "Sportlocatie"). Words that say what you do there stay: cable park, kabelpark, waterski, wake park. Leave it out when `name` is already short. The app shows `Park.compactName` (`short_name`, else `name`) in park detail's title, the park widget, session lists and the label under a session map (also on the Watch). Park lists, search and pickers keep the full `name`.

## Schema (version 1)

Only `version`, `id`, `name` and `location` are required. Everything else may be omitted.

```yaml
version: 1
id: project7-rotterdam            # stable slug, unique
author: Jane Doe                  # optional credit; leave out for Rppl (the default, not shown)
based_on_updated_at: 2026-09-24   # optional, set on user overrides of bundled parks
based_on_revision: 1              # optional, set alongside based_on_updated_at (bundled history.count)
created_at: 2026-09-24
updated_at: 2026-09-24
history:
  - date: 2026-09-24
    description: initial

name: Project 7 Cablepark Rotterdam
short_name: Project 7 Cablepark   # optional: no place or business type; see "Short name"
languages:                        # optional: languages the park works in, main first (BCP-47), see "Languages"
  - en
address: Kosboulevard 35, 3059 XZ Rotterdam
timezone: Europe/Amsterdam        # used to resolve "today"; default Europe/Amsterdam
location:
  lat: 51.979207
  lon: 4.573426
phone: 010 - 2600 110
email: info@project7cablepark.nl
website: https://www.project7cablepark.nl

cables:
  - name: Cable                   # optional ("Beginner", "Advanced", …)
    direction: cw                 # cw | ccw = "full size" (goes round), "2.0" = 2-point cable
    description: optional text
    length_m: 760                 # optional; wins over the length computed from points
    points:                       # optional; listed in travel order, first point is the start
      - lat: 51.97933
        lon: 4.57403
      - lat: 51.98027
        lon: 4.57763
        start: true               # explicit start(s) when needed

opening:
  booking: required               # required | optional | none
  numbered: true                  # with slots: false = blocks are plain start times (hourly), not "Block 3" (not shown in the editor)
  booking_minutes:                # optional: bookable per 1 or 2 hours
    - 60
    - 120
  note: free text
  rules:                          # drop-in / open windows
    - months:
        - 9
      days:
        - weekdays
      open: "14:00"
      close: "20:00"
  slots:                          # fixed-start blocks
    - id: "3"
      start: "14:00"
      end: "15:30"
  exceptions:                     # optional one-offs on top of `rules`, see "Exceptions" below
    - kind: closed
      label: Wind
      dates:
        - "2026-09-25"

prices:                           # a name with one or more amounts
  - name: Skis
    options:
      - amount: "10"
        currency: EUR
        per: hour
      - amount: "15"
        currency: EUR
        per: 2 hours              # or a map per language, see "Languages"
  - name: Day pass
    options:
      - amount: "38.50"
        currency: EUR
        note: kids up to 15
      - amount: "49.50"
        currency: EUR
        note: adults
  - name: Group discount
    options:
      - amount: "-3"              # negative = discount
        currency: EUR
        per: person
links:                            # `booking` shows a "Book online" button
  - kind: booking
    url: "https://…"
  - kind: instagram
    url: "https://…"
sources:                          # optional: pages the data was read from; a rescan starts here
  - "https://…/openingstijden"
facilities:
  - rental
  - bar
description: optional text
wakesys: true                     # optional, default false: this park's booking system is Wakesys (shared by several parks)

# Optional: source for the estimated water temperature feature (opt-in, off by default; see below).
water_temperature:
  provider: rws_nl
  station_id: nieuwegein.lekkanaal
```

### Prices

A price is a `name` with `options`: one entry per amount ("skis": €10 for 1 hour, €15 for 2 hours; "day pass": one amount per audience). `amount` is exact decimal text, signed (negative is a discount); a plain YAML number is read the same. `currency` is an ISO 4217 code. `per` is free text; `person`, `hour`, `day` and `session` are shown in the reader's language ("per hour"), anything else as written ("per season", "1,5 uur"). `note` says who or what the amount is for. The detail screen groups the amounts under the name and formats them in the reader's own number format (`€12,34` or `$12.34`). In the editor people type the amount (`12,34`, `1.234,56`, `12,-`, `-3`) and `ParkPriceParser` reads it. Times are stored as 24 hour `HH:mm` (or `sunset`), dates as `yyyy-MM-dd`.

### Languages

A park may work in more than one language (Brussels: `nl-BE`, `fr-BE`, `en`). `languages` lists them, main language first; absent means the text is as written. A bundled park with price text lists English and Dutch (the app's languages) plus every other language its own site is offered in (Beaver Creek and BetuweStrand: `de`; Lakeside Paradise: `fr`, `de`).

- **Long text** (`description`, cable `description`, `opening.note`) is written **once, in the first language**. It is not translated per language. Price names and facilities stay in one language as well.
- **Short text with units** ("per 2 hours", "kids up to 15") is where a single language breaks, so `per` and `note` of a price option are a map from language tag to text:

  ```yaml
  per:
    nl: per 2 uur
    fr: pour 2 heures
    en: per 2 hours
  ```

  Every key must be in `languages` (matched on the language code, so `fr` covers `fr-BE`, and a park lists each language once); a map without `languages` fails the validator. Plain text still works for a park with one language.
- **Every language, every text:** when a park lists more than one language, each free `per` / `note` has a variant for each of them, also when the words are the same ("Easy Up" in every language). Only the units the app translates itself (`person`, `hour`, `day`, `session`) stay plain. The validator fails on a missing variant.
- **Which variant shows:** the reader's language (exact tag, then same language code), else the park's languages in order, else English, else the plain text. Code: `ParkLanguage.resolve`, `ParkPriceOption.resolvedPer` / `resolvedNote`. In code `per` / `note` hold the English variant (else the first by tag) of a map, for places that want one string.
- **Where the words come from:** use the park's own wording for a language its site is offered in. For English and Dutch, when the site has no page in that language, translate the existing text faithfully: same facts, nothing added. Name in the PR description which variants are the park's own wording and which are translations.
- The in-app editor shows and edits the plain text. Typing in `per` / `note` replaces the variants of that field.

### Opening rules and slots

Rules and slots share optional selectors, all of which must match a date:

| Field | Meaning |
|-------|---------|
| `months` | Month numbers 1–12 |
| `days` | `mon`…`sun`, `weekdays`, `weekend`, `daily` |
| `from` / `until` | Inclusive `yyyy-MM-dd`, for a change of hours from or until a date |
| `dates` | Explicit `yyyy-MM-dd` dates (holidays, special days); listed under their month |

`open` / `close` also accept `sunset` (see Exceptions).

- A park with **rules only** is drop-in: the Today section shows the open windows.
- A park with **slots only** offers each slot on the days it matches.
- A park with **both** offers a slot only when it fits completely inside an open window. Example: Project 7 in September on a weekday is open 14:00–20:00, so blocks 3–6 are available; on weekends 12:30–20:00 adds block 2.
- Several rules may match one day (for example a beginner hour inside the opening window); all are shown.
- No matching rule means closed. **No rules and no slots at all** means the hours are unknown: "Opening hours unknown", never filtered out by the Open filter.

### Display

- The opening-times card collapses rules into one entry per month, listing the specialities (weekend hours, beginner hour, …) as lines under it. The current month is highlighted.
- Today shows "Open from … to …", today's available blocks as chips and the current temperature and wind (WeatherKit at the park location; hidden when unavailable).
- Recurring special days (holidays) use a rule with `dates`; it appears as an extra line under the month of those dates. Unplanned openings, closures and events use `exceptions` instead.
- Today shows notices for the day's exceptions under the hours; a park detail with announced exceptions still ahead gets an "Upcoming changes" card. The list chip reads "Closed · <label>" when a labelled `closed` exception is the reason; otherwise a closed park with a known next opening reads "Reopens on <day month year>" in red, and "Closed" when none is known (grey "Opening hours unknown" when there are no hours at all).
- Cables are called "full size" (`cw`/`ccw`) or "2.0". The map shows an arrow on each start point, pointing towards the next traced point.
- **Opening view of the map:** the parks map opens on the whole country of the device's region setting (`Locale.current.region`), not on the person's location, so it needs no permission. Supported: Netherlands, Belgium and Germany (`ParksMapDefaults.opening(for:)`). Any other region opens on the Netherlands. Adding a country for parks means a new region in `ParksMapDefaults` plus a line here.

### Exceptions

`opening.exceptions` holds announced changes that are not part of the regular schedule: extra opening hours, a closure for wind or maintenance, an event. The regular `rules` stay untouched; an exception sits on top of them for its dates only, and stops having any effect after them. Past entries are accepted and can stay until someone tidies the file.

```yaml
opening:
  exceptions:
    - kind: hours
      label: Extra opening hours
      dates:
        - "2026-09-29"
      open: "17:00"
      close: sunset
    - kind: closed
      label: Wind
      dates:
        - "2026-10-02"
      note: Reopens on Saturday
    - kind: extra
      label: Early start
      from: "2026-10-05"
      until: "2026-10-09"
      days:
        - weekdays
      open: "10:00"
      close: "12:00"
    - kind: event
      label: Wake Battle
      dates:
        - "2026-10-10"
```

| Field | Meaning |
|-------|---------|
| `kind` | Opaque string. `hours`: these are the hours on the matching dates, replacing the regular ones. `closed`: closed all day. `extra`: added next to the regular hours. `event`: notice only, open/closed does not change. Unknown kinds behave like `event`. |
| `label` | Short reason or name ("Extra opening hours", "Wind"), shown in the notice and the list chip. |
| `note` | Longer text. |
| `months`, `days`, `from`, `until`, `dates` | Same selectors as rules. **At least one of `from`, `until` or `dates` is required**; an exception without a date bound is ignored so a forgotten entry can never change every day. |
| `open`, `close` | `HH:mm` or `sunset`. Used by `hours` and `extra`. |

- Precedence per day: `closed` beats `hours` beats the regular rules. `extra` is added on top of either.
- `sunset` (also allowed in normal rules) is not calculated: it is just a name for 00:00 internally, so the park counts as open until the end of that day and closed after 00:00. The UI still says "sunset" ("Open from 17:00 to sunset"), never a clock time; `ParkTimeWindow.endsAtSunset` carries that. Blocks only count when they end before the close, so a `sunset` window offers every block up to 23:00.
- The Open date filter, the list chip and the Today card all read the same per-day schedule (`ParkSchedule.day`), so an exception is reflected everywhere. For a park without rules or slots, an `hours` or `closed` exception makes just that day known.
- The in-app editor keeps exceptions when saving but cannot edit them yet; add them in the YAML.
- "Upcoming changes" on the park page merges consecutive identical days into one period ("vr 1 jan – di 9 mrt"), so a winter break is one row, not one per day.
- Record the source (for example the park's Instagram story and the date you saw it) in the PR description. Exceptions from a story or post are announcements, not the park's regular schedule; do not fold them into `rules`.

### Public holidays

`holidays:` on a rule, slot or exception makes it apply on public holidays, so "Easter Sunday uses weekend hours" is a real rule that works in every year. Holidays are computed in code (`ParkHolidays`), nothing to keep up to date. The country comes from the park's time zone: NL (Europe/Amsterdam), BE (Europe/Brussels), DE (Europe/Berlin) and GB (Europe/London, England and Wales). Other time zones have no holidays.

- Names (snake_case): `any` (every public holiday), `new_year`, `good_friday`, `easter_sunday`, `easter_monday`, `ascension`, `pentecost_sunday`, `pentecost_monday`, `labour_day`, `christmas_day`, `boxing_day`, plus `kings_day` (NL), `national_day`, `assumption`, `all_saints`, `armistice_day` (BE), `german_unity_day`, `epiphany`, `corpus_christi`, `reformation_day`, `repentance_day` (DE) and `early_may_bank_holiday`, `spring_bank_holiday`, `summer_bank_holiday` (GB; New Year, Christmas and Boxing Day move to the next weekday when they fall on a weekend).
- Several names mean any of them. Combine with `months`, `from` and `until` to limit the season.
- A rule or slot with `holidays` **replaces** the ordinary rules on a matching day; without one the ordinary hours stay. An exception such as `closed` with `holidays` does not need dates.
- Holidays that only some German states have (`epiphany`, `corpus_christi`, `assumption`, `reformation_day`, `all_saints`, `repentance_day`) apply only when `opening.holiday_region` names the state (`BY`, `NW`, …).
- Only add holiday rules when the park's own site says so. Without one, the holiday follows the ordinary hours. See School holidays below for school holidays.

### School holidays

`school_holidays:` works like `holidays:` for school holidays: `any`, `autumn`, `christmas`, `spring` (voorjaars-/krokusvakantie), `easter`, `may`, `summer`. The dates live in `ParkSchoolHolidays` (official calendars, source in the file) and the region comes from `opening.holiday_region`.

- NL: region `north`, `middle` or `south` (ministry's advised dates). Without a region only the holidays that are the same everywhere count (`christmas`, `may`).
- BE: region `VLG` (Flanders). The other communities are not in the tables yet.
- Germany, England and the school years after 2026-2027 are not in the tables yet: such a day simply has no school holiday and follows the ordinary hours. Add a school year once a year.
- Order on a day: rules with `holidays` (public holiday) win over rules with `school_holidays`, which win over the ordinary rules.

### Older app versions

App versions before a selector existed skip it, so a rule with only `holidays:` or `school_holidays:` applies to **every** day there (2026.12.2 and older for both). Over-the-air park data reaches those versions too. Give such a rule the dates of the coming season as well (`dates`, or `from` and `until`); newer versions need both to match. Only that season: the park page lists every date. Renew them together with the other hours of the park, and leave a rule out when none of its holidays fall in the season.

### Reopening around a month

A park that says "open again in March" without a date or hours gets `opening.reopens_around: "2027-03"` (`yyyy-MM`). Use it only for an announcement like that; exact hours and `closed` exceptions stay the way to record anything with dates.

- The list chip and the detail read "Reopens around March 2027" (the widgets too), never a day. An exact opening that comes before that month still wins.
- The Open date filter treats the park as probably open from that month on (`ParkDaySchedule.isExpectedOpen`, chip "Probably open") until a day with real hours has passed. `isOpen` stays false.
- Once the month has begun and no hours are published, no later exact date is shown. Fill in the hours or move the month when the park says more.

### Park hours widget

`RpplWidgets` is an iPhone widget extension: **small** (2x2) and **medium** (4x2). Long-press the widget, Edit Widget, pick one park. The picker shows the town and country under each park (`Park.placeSubtitle`; the country comes from the time zone, as park files have no country field) and searches name and address, so the town is searchable, the country is not. Everything is local: it reads the bundled and user park files from the App Group, no network.

- A park in another time zone than the phone's shows its zone name (`Europe/Amsterdam`, never `UTC+2`) in small type under the time (`ParkTimeZoneNote`); a park with the same clock as the phone, even in another zone, shows nothing. The Top parks widget never shows it.
- No park picked: the widget (and the gallery preview) shows the rider's most visited park. The preview always reads "Open today until 19:00". Without any visits it shows "Choose a park" with a hint to edit the widget.
- Shows the park name (never cut off: it wraps and shrinks) with the town in small type under it (`Park.cityName`, from the address); the town drops out when there is no room. No street address.
- Widgets use the Rppl look: backdrop gradient with an accent glow, `RpplText` / `RpplMuted` text (copied colorsets in `RpplWidgets/Assets.xcassets`), no logo.
- Dot: green = open now, yellow = opens later today, tomorrow or within 3 days, red = closed (also when the next opening is more than 3 days away, where the text names the reopening day). Only green is a filled dot; yellow, red and grey are open circles (colour-blind cue, widgets only). The Parks list badge and map pin use the same colours (`ParkOpenStatusDetail.badgeColor`).
- Text: `Closed`, `Open tomorrow from 10:00` (drops to `Open tomorrow` when the line does not fit), `Open in 3 days`, `Open today until 20:00`, `Open today from 14:00 to 20:00` (`sunset` stays English). A park with no opening times reads "Opening hours unknown"; a park with no known next opening reads `Closed`.
- The medium widget draws every traced cable (`ParkTrace`) in the Rppl accent, all on one scale so they stay in proportion, with the same line width everywhere and a dot on each start; a full-size cable closes back to its start. No trace, no art.
- Tapping the widget opens the park (`rppl://park/<id>`, `ParkDeepLink`, all links in [DeepLinks.md](DeepLinks.md); the Parks tab handles it in `ParksView`).
- Logic is `ParkWidgetState` (wraps `ParkSchedule.statusDetail` and `nextOpening`), `ParkWidgetTimeline.changeDates`, `ParkTrace` and `ParkDeepLink` in Core. The timeline has one entry per window start, window end and midnight, so the text flips without the app running.
- `ParkStore` calls `WidgetCenter.reloadAllTimelines()` after saving or removing a park, so an edited park shows right away.

### Top parks widget

Same extension, **small** (top 3) and **medium** (top 6, two columns). No configuration: it lists starred parks, most visited first (ties and unvisited by name), each as `name` plus one short line (`Open until 19:00`, `Open from 12:00 to 21:00` (not open yet today), `Open tomorrow from 10:00` (or `Open tomorrow`), `Open in 3 days`, `Reopens on 1 Apr 2027`, `Closed`, `Hours unknown`). Tapping the widget opens the Parks tab on nearby parks with the Favourites filter on (`rppl://parks/favorites`, `ParkDeepLink.favoritesURL`; `ParksView.openFavorites`). With 3 or fewer starred parks the medium widget uses one full-width line per park (larger text, up to two lines before it shrinks). No starred parks reads "No favourites yet".

- The widget cannot read the app's favourites or the session logbook, so the Parks tab writes a `ParkWidgetSnapshot` (starred ids + visit counts) to the App Group (`ParkWidgetSnapshotStore`) and reloads the timelines when it changes. Starring a park updates it at once; visit counts refresh when the Parks tab loads. An empty logbook never clears old counts.
- Name and status shrink to 70% and are then cut off with an ellipsis.
- Ranking is `ParkWidgetSnapshot.topFavorites` / `mostVisited` in Core.

### Water temperature (opt-in)

- Off by default (Settings → "Park water temperature"). When on, a park with a `water_temperature` source shows an estimated reading next to the weather row.
- `water_temperature.provider` is an opaque provider id: `rws_nl` (Rijkswaterstaat WaterWebServices — CC0-licensed Dutch government open data, `station_id` is a location code), `hic_be` (MOW-HIC KiWIS service — Flemish government open data for Belgium's navigable waterways), or `vmm_be` (VMM KiWIS service — Flemish government open data for Belgium's non-navigable waterways). Both Belgian providers share the same KiWIS REST API shape, just different hosts/databases; `station_id` for either is a KiWIS `ts_id`, not a station code. A new provider (another country's open-data API) is a new entry in `ParkWaterTemperatureProvider`'s fetcher registry (`Rppl/Parks/ParkWaterTemperatureProvider.swift`), not a schema or architecture change.
- Always the nearest official station's reading, not a sensor at the park — shown with an "Estimate near <station>, via <source>" caption. Some stations report infrequently (see `wetnwild-alphen`'s comment), so the reading can be from earlier in the season, not necessarily "now".
- `RpplCore` only defines the shape (`ParkWaterTemperatureSource`, `ParkWaterTemperature`, `ParkWaterTemperatureFetching`); the actual HTTP fetch, caching (max once per 4 hours per station) and failure backoff live in the `Rppl` app layer, mirroring `ParksWeatherProvider`.
- A reading older than 48 hours is treated as unavailable (`ParkWaterTemperatureProvider.maxReadingAge`) — a station that stopped reporting doesn't show a stale number. Unlike park weather's fail-open convention, the park screen shows an explicit "Not available" row whenever the setting is on and no fresh reading came back, whether the park has no `water_temperature` source at all, the fetch failed/timed out, or the latest reading is too old.

### Wakesys badge

- `wakesys: true` marks a park whose booking system is Wakesys (several parks share the same booking platform, under their own accounts/subdomain). Optional, defaults to `false`/absent.
- Shown today only as a "Wakesys" chip on the park card and on the detail page's booking button — not used to filter or group parks yet.

### Cable length

`length_m` is used when present. Otherwise the length is computed from `points`; loop cables (`cw`, `ccw`) include the closing segment back to the first point, `"2.0"` cables count the traced line once. With neither, no length is shown.

### Visits

A logbook session counts as a visit to a park when its track center is within 750 m of the park pin or any traced cable point (`ParkListing.visitRadiusMeters`).

### Last session widget

`LastSessionWidget` (same extension, **small** 2x2 and **medium** 2x4) shows the newest logbook session: place, start time, Sets and Laps, duration and riding share. The medium widget adds the riding ring and the brown sets bar from the session detail (every set at its real start and length, with start and end time under it). Bar, ring and timeline use the app's sizes (8 pt bar, 9 pt ring, 14 pt timeline). A manual session has no measured time, so it shows counts only; an unknown count reads "-".

- The widget cannot read the logbook. `SessionCatalog` writes a `LastSessionWidgetSnapshot` to the App Group (`LastSessionWidgetStore`) after each load and reloads timelines when it changed. An empty logbook never clears the widget.
- Tapping opens that session: `rppl://session/<id>` (`SessionDeepLink`, handled in `ContentView`).
- Colors come from the copied `RpplMetric*` colorsets in `RpplWidgets/Assets.xcassets`.

### Parks in Spotlight

Every listed park can be found from the iPhone search (swipe down on the Home Screen): by name, short name, town, country, or a general word like "wakeboard" or "kabelpark". Tapping a result opens the park, and the result offers directions. The index stays on the phone; nothing is sent anywhere.

- What is indexed is `ParkSpotlight.entries` in Core: title = `name`, the line under it = `Park.placeSubtitle` (town and country, in the phone's language), keywords = `short_name` (when it adds a word) plus `ParkSpotlight.genericKeywords`, and the pin position. Permanently closed parks are left out, like in the list and map; custom and edited parks are in.
- The result's identifier is the park link (`rppl://park/<id>`, see [DeepLinks.md](DeepLinks.md)). A tap arrives as a `CSSearchableItemActionType` activity; `ContentView.onContinueUserActivity` reads the park from it (`ParkSpotlight.parkID`) and sets the same `openParkID` the widgets use.
- `ParkSpotlightIndexer` (app layer) keeps its own named Core Spotlight index and rewrites it in one batch. The batch's client state is `ParkSpotlight.fingerprint`, a hash of all entries: a launch with the same parks reads it and does nothing, an index the system dropped has no state and is filled again, and a failed run stores a state that matches nothing, so the next sync tries again. Bump `ParkSpotlight.layoutVersion` when the entry layout changes.
- `ParkStore.reload()` is the only hook. It runs after a save, a delete and a park data update (also in the background), and when the Parks tab loads.

## Cable badges

The Parks list shows an icon on the distance chip and one badge per cable (direction symbol and length from `ParkCable.effectiveLengthM`; untraced cables show no length). Direction badges are tinted like the 2.0 hint.
