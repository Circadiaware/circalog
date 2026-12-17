# Import sleep files from other diaries

The public 0.48.0 baseline opens Circalog SQLite backups, offers a guided converter for a manually entered legacy entry and writes analysis CSV. It has no reader for a Sleep as Android backup or another vendor’s file.

## Approaches

- **Run the upstream package as-is.** [`@sleepdiary/core` 0.1.0 at `b71c7db53aed6890a0e78948ecfc68e8e99e1173`](https://github.com/Circadiaware/sleepdiary_core/tree/b71c7db53aed6890a0e78948ecfc68e8e99e1173) is JavaScript with no Dart library or native Flutter binding. Its high-level loader uses browser globals and loads JSZip, ExcelJS, timezonecomplete and timezone data from CDN URLs when absent. Embedding it would require an offline JS runtime and adapted loader for each supported OS. The upstream Standard projection also discards source-specific data and can infer sleep and dates. The exact upstream license is MIT; it permits use within Circalog’s GPLv3 distribution with the upstream notice intact. The pinned commit is dated 2022-06-06 and the inspected fork reports its last push on 2022-11-01.
- **External conversion to Standard JSON.** This is a useful recovery route for files outside the supported signatures. It adds a tool and an extra handling step for private data, and upstream conversion can discard ratings, samples and source events.
- **Selected: port the readers into a bounded Dart module.** Use the existing native document chooser on all five platforms, add no JavaScript runtime or external service, and send normalized rows through the existing M8 SQLite staging, preview, and merge. Use only locally available pinned packages for XML and hashing. Do not copy upstream example diaries.

## Reader coverage and interpretation

| Upstream engine | Input and boundaries |
|---|---|
| Sleep as Android | `sleep-export.csv` or ZIP containing that member. Retain the recording interval, original named zone and wall stamps, ratings, comments, tags, known markers and samples; do not make a sleep onset out of recording start. Do not read alarms, preferences or other archive members. |
| Fitbit | Legacy `Sleep` CSV, both documented date forms. Preserve both recorded endpoints and aggregate minutes. Unknown wake placement must not produce a notch. Refuse to infer daylight-saving offsets from elapsed minutes. This is not a Fitbit API or modern account-archive importer. |
| Plees Tracker | `sid,start,stop,rating` CSV using epoch milliseconds. Preserve the source rating and numeric record ID. |
| Sleepmeter | The multi-section CSV, including offsets, bedtime, wake, dated interruptions, tags and custom labels, quality and notes. Distinguish a known zero-sleep night from a positive sleep interval. |
| SleepChart 1.0 | Explicitly selected `.tim` binary, 12-byte little-endian records, spreadsheet-minute rounding and original flags. No header exists, so never select it by fuzzy content detection. |
| Activity Log | Activity start/end CSV and workbook; the raw timestamps are activity evidence. Derived inactivity is labelled separately and excluded from sleep analysis. The separate upstream preprocessor converts browser history and calendar data into Activity Log; these are not sleep/wake recording files. |
| Spreadsheet Table | CSV and OOXML workbook tables with identifiable endpoint columns and optional status and comments. Refuse unrelated tables. |
| Spreadsheet Graph | OOXML workbook with bounded, identifiable date/time axes and labelled sleep/wake styles. Report ambiguous layouts or styles rather than guessing a person’s schedule. |
| Standard | Standard JSON and its tabular spreadsheet representation. Preserve reported sleep/wake and durations, notes and tags. Reject unsupported statuses as such, rather than making them sleep. |

## Journey and invariants

**More → Data & devices → Import a sleep diary → Choose a destination diary → Preview changes → Confirm import.** Pause for an explicit source UTC offset when a format supplies only clock readings; preserve numeric offsets when present. Source details are available on the imported entry. Use stable source-scoped entry IDs where the format supplies a usable ID, and content identities where it does not. Repeated inputs are no-ops; an amended stable-ID record is a competing revision, not an overwrite or deletion revival. Never combine independent people by name. Warn about source limitations and discarded data before committing. Personal tags and ratings remain in the owner’s entry details rather than becoming shared definitions by default.

The preview changes no persistent rows. Confirmation uses M8’s change stamp, verified pre-import recovery, and atomic merge; dismissing or failing it must preserve the initial diary. Existing backups and pairing use the existing schema, including `additional_data` retained in entry revisions. No writer for any external format, telemetry, upload, new file permission or speculative sleep inference as diary truth.
