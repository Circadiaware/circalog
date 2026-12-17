# TODO

## Sleep diary import verification

* [ ] Review the [pinned format coverage and synthetic journeys](docs/decisions/0015-sleep-diary-import.md). Exercise the native picker, explicit owner mapping, review, recovery and imported-entry correction on Android, iOS, Windows, macOS and Linux (including GNOME and KDE on X11 and Wayland). Use synthetic files only; check screen-reader announcements and text scaling using the native targets.

## M9 file conflict verification

* [ ] With isolated destinations, extend the [M8 native checks](#m8-portable-exchange-verification) to the [Friday comparison and returned question deletion](docs/decisions/0011-m9-evidence.md#file-journeys-and-representative-failures). Check focus, spoken alternatives, keyboard and touch, cancellation, deferred drafts, reopening, fixed end and settled totals on Android and iOS, Windows, macOS and Linux (GNOME and KDE, X11 and Wayland). The Windows and Android integration runs used real files with injected selections. Check a repeated hour after a device time-zone change and recovery from actual process interruption on isolated test systems.

## M8 portable exchange verification

* [ ] With isolated local destinations on Windows and Android, drive the native folder/document picker for SQLite and CSV, reopen the saved backup, cancel each dialogue and check a failed or incomplete provider write. Verify readback, no false success, preservation of earlier files, accessibility focus and a safe retry. The [M8 app runs](docs/decisions/0010-m8-evidence.md) used real files with injected selections. Repeat Android packaging with the approved stock native input when available.
* [ ] On iOS, macOS and Linux (GNOME and KDE, X11 and native Wayland), exercise local file grants, cancellation, readback, import and both resets with synthetic diaries. Check phone orientations, scaled text, keyboard and screen-reader navigation where applicable. Include native assistive access on Windows and Android.
* [ ] Revisit automatic legacy file parsing only with an authoritative layout and approved synthetic examples covering headers, record boundaries, escaping, tag encoding and gap fields. Manual conversion already accepts original tag IDs, external start/end offsets and Circalog start/duration/tapped tuples. Before raising the 32 MiB limit, measure peak memory and responsiveness with a large synthetic household, preview and recovery.

## M7 measured light verification

* [ ] With an authorized sensor-equipped phone, check [fresh readings and their limits](docs/decisions/0009-m7-evidence.md) on a synthetic diary. Change the illumination between Start and End, compare the sample and receipt clocks, then correct Start and reopen. Check that opting out and leaving the app end listening. An emulator reading does not establish physical illuminance or accuracy.
* [ ] On a sensor-equipped Windows desktop and on Linux with the system ambient-light service, run the same journey. On Linux, check GNOME and KDE on X11 and native Wayland, a fresh change in lux, relative units, silence, denied access, overlapping requests and claim release. On iOS and macOS, check the unavailable path on native builds; revisit capture only with an applicable public, foreground, one-shot lux source.
* [ ] When the pinned pre-packaging database library is available through an authorized cache, run the stock Android build and check the packaged ABI and native Coffee journey. The emulator checks used verified, previously packaged x86_64 bytes for a debug-only input.
* [ ] Check the Log toggle, confirmation, Night speech and correction with system text scaling, native rotation, keyboard and screen readers. Use the same entry before and after the edit.

## M6 native verification

* [ ] Before claiming native coverage beyond the Windows and Android integration runners, repeat the [populated Graphs → Analysis correction](docs/decisions/0008-m6-evidence.md) on iOS, macOS and Linux (X11 and Wayland). Prioritize the phone path and verify that the saved end survives reopening.
* [ ] On suitable native test targets, check real rotation, system text scaling and screen-reader access to the Graphs action, wake choices and contributing entries. The integration binding exercises a constrained viewport and text scale with platform semantics suppressed.

## Additional ideas

Additional implementation details to complement the specification:

* circalog add a mode to track phone usage and auto input events, this way it can make an actogram out of smartphone use and infer indirectly sleep. Can be enabled for an event type, eg, Wakefulness. Smartphone usage is likely a very good proxy estimator of the wakefulness period since we use smartphones so much all the time!
* Add vibration feedback when tapping widgets to track or untrack sleep https://www.youtube.com/watch?v=rAVV4kAYlI8
* App needs to implement a homescreen widget to tap, like plees-tracker (open-source) and sleepmeter (closed-source) do.
* App also needs to implement tapping widgets on the lockscreen, and hide time if possible, or being tappable (for the sleep diary) by pressing physical buttons, to allow to run sleep studies without having the user look at the time at night when they are trying to sleep (a major recommendations by sleep clinicians - although not necessarily backed by evidence, but without a tool to test, we cannot know if this makes a difference or not - currently, paper sleep diaries are used, and they can't be used at night due to this constraint, so clinical sleep diaries do not represent faithfully sleep fragmentation nor even sleep onset and offset times since the user is instructed not to look at the time!).
* Deno modern typescript engine, can cross-compile for Windows, Linux and MacOS: https://docs.deno.com/runtime/manual/tools/compiler
* get inspiration from UI of https://github.com/SamAmco/track-and-graph great tracking and grouping of events types, and great duration charts and correlations, and previously entered tags are suggested
  * but no 24h chart so cannot correlate start times and end times, and no explicit start time, only based on duration and end time, so very unintuitive to modify an event. also no margin on tapping. and very difficult to modify existing entries.
* SUPER IDEA: to mimic how it's easy to notice errors and modify on a paper sleep graph, when editing an event, show a previsualization of this event on the sleep graph as well as a few days earlier and later (if available) for context, so it will be much more easy to spot if the event looks alright, and fix mistakes.
* SUPER IDEA: also do it like calendars: allow to edit directly on sleep graph, to create a new event on a 1h block where the user taps, or if holding on an already existing event, it will open in edit mode. No need to be able to resize as on a computer, but at least to.open the event in edit mode from the sleep graph will make it much easier to modify the sleep graph aposteriori.
* SUPER IDEA: add a multi-point-events type, where we can select "coffee" or "alcohol" or other similar types, and it will show up on the sleep graph as the first letter eg, "C" for coffee, "T" for tea, "A" for alcohol, etc. Similarly to paper sleep diaries. And it would be faster to input for user too. Also allow in the options to define how many letter to use, eg, first 2 letters to show "Co" for coffee, "Th" for tea, etc. This will allow to differentiate words starting with the same first letter.

* [ ] tapping interface ala track and graph, with recording but bigger button or in fact default when tappinp big square, then a small button to see list, and another to add. So we can do everything from tapping interface.
    * [ ] Quick short input dialog.
    * [ ] tapping interface should be a dashboard including graphs, to see everything at a glance. But may bias users, we want a sober input interface for sleep medicine because of cognitive hyperstimulation hypothesis.
    * [ ] editing events on graph: tap a bar on graph and it opens the relevant event. Allows to edit semi-visually, mimicking a paper sleep graph.
    * [ ] add on tapping/dashboard page some charts: daily duration histogram + hour of starting line (so a 2 axis graph, in one chart) for light therapy exposure, this is extremely useful to monitor and correct light therapy usage.

* [ ] at first startup, ask user to estimate the average time they take to fall asleep once they really try or taf the app (they can change later but it's important for accurate estimation of sleep duration and fragmentation). And same for wake up (usually it's the same time).
* [ ] flutterflow?
* [ ] inspiration ui for questions maybe? https://gitlab.com/zerodogg/org.zerodogg.migraineLog

* [ ] circalog update mock up app to add (inspired by Track & Graph):
    * [ ] when tap on a sleep bar, links to edit the event
    * [ ] overhaul the tapping dashboard to add two mini-buttons on each event type: one button to add a new record directly, and one to view list of records.
    * [ ] add on tapping/dashboard page some charts: daily duration histogram + start time, points diamonds and line (so a 2 axis graph, in one chart) for light therapy exposure, this is extremely useful to monitor and correct light therapy usage.
    * [ ] subtype of event?
    * [ ] quick dialog show tags in alphabetical order on multiple lines, allow scrolling
    * [ ] quick dialog place ok and cancel button always reachable so the user can quickly just accept or delete without having to scroll
          
* [ ] Use either dart flutter, or react-native. Or Tauri?
    * [ ] Consider https://github.com/tamagui/tamagui for same styling 100% parity between react-web and react-native
