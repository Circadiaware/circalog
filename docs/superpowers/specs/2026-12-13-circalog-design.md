# Circalog · One tap now, a diary you can correct later

**Design approved 13 December 2026** · Tap **Start sleep**, see that the start is saved and put the phone away. Tomorrow, the same button says **End sleep**. No running recorder, form or connection needed.

```text
PHONE · Log, just after the first tap

[Inez ▾]      Fri 11 Dec      [Night]
Saved on phone · Waiting for laptop
Inez · Sleep started 23:10   [Undo]
[Edit entry]     [Start interruption]

┌────────────────┐ ┌───────────────┐
│ ■ End sleep    │ │ • Log coffee  │
│ since 23:10    │ │ last 16:05    │
├──────┬─────────┤ ├──────┬────────┤
│ + Add│ Entries │ │ + Add│ Entries│
└──────┴─────────┘ └──────┴────────┘
[▷ Start meal]    [▷ Start light therapy]
              …          [All types]

  Log      History    Graphs    More
```

The large face records **now**. Below it, **+ Add** opens a draft for a missed entry and **Entries** shows that type’s history. Favourites stay in the same thumb positions; feedback never covers a button. Active tiles show elapsed time and a stop symbol. Off-screen activities get an **Open** shortcut.

**From Log with a visible tile:** coffee 1 tap, check 0; start 1, check 0, end 1 after reopening; change person 2; missed coffee 1 + set time + Save. These are design counts.

**Settled:** Flutter and Dart, Android and iOS first, equally effective desktops, local records, portable files, direct encrypted pairing and wake-time views with **Daily** shown by default. **Approved:** the layout and remaining defaults below.

## One night, two people, two devices

1. **16:05 · Shared phone.** Inez taps **Log coffee**. “Inez · Coffee saved 16:05” offers Edit and Undo. She taps **Inez ▾ → Leo**, starts Leo’s meal, then switches back. His meal stays open in his diary. Each device remembers its own selection. The header, receipt, editor and graph name the person. Profiles share definitions, not entries; switching is not a security lock.
2. **23:10 · Offline.** She starts sleep. The button responds immediately: “Saving…”, then the receipt above, one screen-reader announcement and optional vibration only after the local save. She closes the app. At **07:10** after a restart, “Inez · Sleep · 8 h since 23:10” offers **End sleep**. If saving fails, “End not saved · Retry 07:10” retains her tap time and input. The saved start remains open.
3. **08:00 · Laptop.** “Last received yesterday 18:00 · Waiting.” The laptop cannot know about an unsent start. With both apps open and reachable on the same local network, direct pairing delivers the night once. Had only the start arrived, the laptop could have ended that same entry. Until durable receipt, both sides show waiting.
4. **Correct from Graphs.** Inez started ten minutes earlier. Select the bar, press **Start −5 min** twice, **Save**: four actions from an unambiguous visible bar, five from Log via Graphs. Preview **11 Dec 23:00 → 12 Dec 07:10 · 8 h 10 · End unchanged** against adjacent nights. Save preserves selection and scale, updates History and statistics, then syncs when both apps are open on the same network.
5. **If edits collide:** “Two starts for Friday · Laptop 23:00 / Phone 23:15 · End 07:10.” Compare both with the previous 23:10. Choose either, enter another time or **Decide later**. Preserve both versions and the draft. Mark the disputed night and explain its exclusion from settled totals.

```text
WIDE · Graphs · Inez ▾       [7 nights] [Filter] [List] [+ Add]
Log       │ Night beginning    10 Dec    11 Dec │ Edit sleep
History   │ 23:00                █        ▣     │ 11 Dec 23:00 [−5] [+5]
Graphs    │ 03:00                ╎        █     │ 12 Dec 07:10
More      │ 07:10                █        █     │ 8 h 10 · no breaks
          │ Thu: awake 20 min   Fri: selected   │ [Cancel] [Save]
```

**Same endpoints, different nights:** Thursday’s interruption leaves 7 h 50; Friday has 8 h 10. Wide Log puts the tiles beside recent entries. Wide Graphs pairs the plot with its editor. In landscape or a narrow window, collapse to a full editor with a neighbouring-days preview when two panes no longer fit. Preserve person, draft, range, selection and focus on resize.

## How it feels to use

**Quiet by default.** Start with a local **Me** profile and ready-to-use tiles. Rename or add people from the switcher. A form-first home adds a step; automatic sorting moves targets. Rank only unpinned types by use or alphabetically. Chart previews are optional here.

**Colour and typography.** Ink-black nights, warm paper by day, tabular times, high-contrast type, indigo sleep bands and amber light marks. Pair colour with words, outlines and shapes. **Night** hides clock and elapsed labels on Log, including speech unless revealed; retain person, action and save status.

**Reach and access.** Target at least 48 × 48 logical pixels with gaps. Stack tiles and wrap enlarged text. Give each action visible focus and a spoken label, e.g. “Inez, Sleep, started Friday 23:10, End sleep.” Tab between groups, arrows within them, Enter/Space to activate, Escape to cancel. Save/Cancel stay above the keyboard; Back protects a changed draft.

**Two sleep taps by default.** Start and end are self-reported, not detected. Bedtime and getting up stay unknown unless supplied. Opt into **In bed → Mark sleep start → Woke up → Out of bed** for four explicit taps. Each survives closing. Enter missed stages later; never invent onset from bedtime. Long-press duplicates Edit, not a required stage. Label any user-applied latency estimate separately.

**Short events count.** Ending after six minutes saves six minutes. Replace automatic cancellation with a configurable 15-minute **Undo last step**. Undo End reopens the interval; Undo Start retracts it. If the entry changed, show the difference first. History retains Edit and recoverable Delete.

**Interruptions and overlap.** **Start interruption → Resume sleep** records a gap. The action stays available on the active tile; choose **End at wake time** if sleep never resumed. Add interruptions in any order, as awake or sleep spans. “About 20 min” with unknown placement gets a labelled duration, not a fictional notch. Keep uncertain totals separate. Link sessions without filling the time between them. Other activities can overlap; a manual entry never closes a running tile.

## The graph is also an editor

- **Graphs** opens a 24-hour-by-date diary. Default sleep columns run noon to noon, labelled by starting date; offer midnight and custom boundaries. Outline time in bed, fill reported sleep, cut known interruptions, leave ongoing ends open. Stack overlaps in lanes. Mark points with symbols or short labels such as **Co**. Selecting either side of a day boundary opens one record.
- **Personal views:** save “Wake time + light” per person. Choose endpoint markers, durations, points, colours and labels. Filter types or highlight tags in context; **Show all** resets. Swipe to pan or pinch to zoom; Previous/Next, date range and Fit/Zoom buttons do the same. Long-press a legend item or open its settings.
- **Tap empty space** or choose **+ Add** at a selected hour for a dated draft, with a one-hour suggestion for intervals. Dense marks open a chooser. **List** exposes the same filtered records, gaps and edits to keyboard and screen-reader users. History adds search, date grouping and filters by type, tag and answer. The shared editor offers Undo/Redo, independent dates and times, and Now per field. Without a selected date, start from today. Flag invalid order; never silently shift a date, endpoint or interruption.
- **More views:** sleep clock, wake-time changes and duration trends, plus light-session duration against start time. The wake-time graph opens in **Daily** with a one-tap **Daily / Episodes** switch. Stats inside Graphs shows counts, exclusions, mean, median and spread by type and tag, with a route back to contributing entries. Label hours of duration separately from changes in wake time. Open intervals are visible, not completed samples.

**More → Customise.** Configure points, durations, stage labels, pins, day milestones and ordered questions. Entries accept searchable alphabetical tags, notes, links and clearable ratings, Yes/No or text. Ask on edit, after start, after end or at the next start of that type; the last case names the **previous** entry for that person. Save the tap first; flag missing required answers as **Incomplete**.

**More → Data & devices.** Share study definitions even from an empty diary. **Reset this participant on this device** names the person, warns about unsent changes and offers a separate backup before confirmation. Revoke their pairings locally and clear their records, drafts, caches, pending changes, identity links, keys and app-managed recovery copies. Reuse only approved, non-personal study definitions with a fresh profile ID. A full local reset also removes all other profiles and definitions. Neither reset erases other devices or previously shared copies. Ordinary **Delete entry**, by contrast, syncs a deletion marker.

## What makes the design reliable

**One Flutter application, three responsibilities.** Flutter owns responsive screens, accessible controls, focus and drafts. Shared Dart diary logic owns validation, stage changes, time calculations and graph data. A local SQLite store owns durable records, versions and transactions. Query by person and visible range, including intervals crossing its edges. Use one layout for drawing and hit testing; the accessible list selects the same record IDs.

**Tap → commit → display.** Bind each action to its person, type, original instant, expected stage and unique operation ID. Save event, stage, operation ID and pending change together. Refresh from committed state; check the ID before retrying an uncertain write. Derive active tiles from stored events, not a timer or global tap table. Keep the original stages if a type changes. If two devices started the same type independently, show both starts rather than guessing which to end.

**Proposed changes to draft 0.7.5:**

- Give profiles and definitions stable random IDs and each event its own ID from the first tap. Preserve existing IDs; names and timestamp hashes alone cannot distinguish simultaneous records. Permit an open event with no end, or only bedtime so far. Preserve original taps, edits, creation and modification times, tag/question links, answers and unmapped import data.
- Keep UTC instants plus original offsets and named zones when known at each endpoint. Label the graph zone, mark skipped/repeated hours and ask which occurrence a repeated time means. **01:30 +02:00 → 02:30 +01:00 is two elapsed hours.** Anchor dated gaps when a start changes; convert relative offsets at interchange. Flag gaps outside the corrected interval or imports missing a zone instead of guessing.

**Portable file.** Read one consistent SQLite snapshot into a new, versioned file. Choose whole household, one person with definitions, or definitions only. Include in-scope open events and merge history; exclude pairing secrets and unrelated records. Verify the closed file before reporting success. Import into staging, check version, integrity and references, preview changes, preserve a recovery snapshot and recheck intervening edits before one atomic merge. An interrupted import must leave the original usable. CSV serves analysis, including definitions. Convert the legacy diary format’s tags and gaps; preview uncertain matches or losses.

**Who and what travels.** For import or pairing, never merge independent profiles by name. Preview the owners and records; explicitly map to an existing person or keep separate. After reset, old files require fresh review: never silently restore deleted records or reconnect an identity. A one-person exchange includes only that diary and approved relevant definitions, not other people’s records, metadata or global settings. Isolate conflicts and require review before changing any shared definition for other profiles.

**Device sync.** The first version is direct encrypted pairing by QR or a verifiable code. Both apps must be open together and reachable on the same local network to exchange changes; local capture continues otherwise. Queue changes until each paired recipient confirms a durable save. Show waiting, last receipt, pending changes, conflicts and Unpair. “Uploaded” does not mean “Received on laptop”. Portable files remain. Asynchronous relay or user-selected storage is a deferred alternative only.

**One merge rule for both routes.** For entries and definitions, keep revision IDs, parent links and deletion markers. Apply new records and known successors, ignore repeats, preserve divergent versions for review, including edit versus delete. A resolution references both parents. Unknown ancestry requires comparison, never a device-clock tie-break.

**Real light, separate from light therapy.** On current-time taps, request a fresh reading automatically where available, with a visible opt-out. Never wait for it to save. Example: **0.6 lx · phone sensor · 23:10** stays at 23:10 after Inez corrects sleep to 23:00. Store a separate observation for the original person with source, sample time and receipt time. Label receipt-only times. Distinguish true zero from unavailable, denied or stale. Release the listener promptly. Never derive lux from a manual entry, backfill history or extrapolate overnight exposure.

**Platform boundaries.** Small native adapters handle file selection, secure key storage, haptics and public sensor access. Other sensors, widgets, OS quiet modes and clock hiding outside the app depend on permission and capability. No background recorder. No online account required.

**Scope.** The concrete diary, editing, analysis and exchange features in the existing specification and mock-up come before Borbély Process C and S. The estimate view on p. 23 waits for the owner’s algorithms. Older ideas such as continuous location or phone-use tracking are speculative, not requirements. On-device models, an OpenAI-compatible API and ACP (meaning and partner unspecified) remain optional future additions. Never disclose a diary automatically or overwrite observations with estimates.

## What would justify calling this an improvement?

The mock-up’s tiles already say what happens next. Keep that advantage; bring the person out of the menu (p. 5) and make the plotted bar itself an editor shortcut (p. 18). Compare **log → confirm → correct** against both the mock-up and familiar Android diary: count actions, hesitation, errors and recovery. Reject a design that loses a short interval, changes the other endpoint or requires sight or precision dragging. A second import must neither duplicate entries nor revive a deletion.

Windows and Android (emulator) are the routine future pair. Real lux needs a sensor-equipped device. Check portrait and landscape, scaled text, keyboard and assistive access on Android, iOS, Windows, macOS and Linux GNOME/KDE on both X11 and native Wayland. These are evaluation criteria, not results.

### Confirmed approaches

**A · Direct pairing.** The first version exchanges encrypted changes only while both apps are open together on the same local network. Portable files remain. Asynchronous relay or user-selected storage is deferred, with no guaranteed background sync or imposed service.

**B · Wake-time change.** **Daily** opens by default. It compares one clear wake per consecutive diary day, using the final wake of explicitly linked sleeps. Monday 07:10 → Tuesday 07:30 is **+20 min** on the local clock, versus **24 h 20 elapsed** with unchanged offset. Wednesday’s unlinked wakes at 05:00 and 09:00 both appear, with a gap until one is chosen. Missing Thursday breaks the line; Friday is not compared with Wednesday as consecutive days. **Episodes** compares every successive independent wake, including both Wednesday times, without labelling naps. Switching views does not alter records. Here weekdays refer to the dates of waking; overnight graph columns remain labelled by their start date.

### Source map

- `CORE_VALUES.md` lines 1–33 and `AGENTS.md` lines 3–5 govern the experience and stack. `README.md` lines 9–19 describe capture, portability, study templates and the mock-up. The current Flutter decision supersedes older toolkit suggestions.
- `docs/penpot_backups/latest/Circalog-penpot-mock-up-app.pdf`: pp. 1–5 tiles, stages and navigation; 6–11 entry types, tags and ratings; 12–16 history, editing and filtering; 17–22 statistics, graph, highlight and selector; 23 future estimates; 24–26 clock, wake changes and duration. Page 26 reuses the wake-change axis wording; the proposed duration chart uses hours.
- `docs/circalog-format-spec.md` draft 0.7.5: lines 5–122 storage and relationships; 126–216 event semantics, gaps and provenance; 218–334 tags, taps, profiles and options; 336–454 questions; 456–516 sync alternatives, export and interoperability. The proposed open-event, Undo, incomplete-answer and revision rules deliberately resolve tensions in that draft.
- `docs/circalog-todo.md` lines 36–43 describe previous-day statistics and the last wake for linked events. PDF p. 25 says “Difference between two consecutive wake up times”. Neither selects among unlinked sleeps. Format lines 130 and 158 distinguish optional Nap tags from recorded wake times.
- `TODO.md` lines 5–32 and `docs/circalog-todo.md` lines 4–35, 63–105 inform shortcuts, previews, filters, charts and sensors. The 12 December 2026 framework comparison, sections “Real light readings” and “How the diary moves between devices”, informs the platform boundaries. Specific libraries, transports and platform behaviour remain unverified.
