# Changelog

All notable changes to this project are recorded here. The format follows
[Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## v0.5.0 (2026-12-25)

For all of it, robosled 1.1.0 is needed on this Mac and on the machines in Settings, and shuntman
1.1.0 for the order of the machines. With older ones the app works, without what needs them.

### Added

- Machines: with shuntman on this Mac, drag the machines into the order CI jobs go to them, or use
  Move up and Move down in a row's menu. This Mac is one of them. Those asleep or off are grey, with the
  place they return to. The order is for CI jobs: other runs stay where they start, unless you let
  them go elsewhere. This needs shuntman 1.1.0 here, and robosled 1.1.0 on each machine, which
  gives the machine's name; one without it says "update robosled".
- Keep free, a slider under each machine in Settings, sets that machine's reserve over `ssh`.
- A run sent to another machine has a row under "On other machines", with the machine's name and the
  time since. One that still looks for a machine stands under Waiting, and counts as waiting in the
  menu bar icon and under Machines. Cancel, on both, needs robosled 1.1.0 on this Mac.
- Each machine's line, and its name in Settings, says how many threads it has, from robosled 1.1.0 there.
- The Docker block marks shuntman's CI containers and says what they take together. With the block
  open, the VM's own part of the bar says its own figure under the pointer.

### Changed

- The app needs robosled 1.0.0 or later. It was 0.8.0.
- With nothing running here and a run on another machine, the header says "No job on this machine",
  not "Idle".
- The machines in Settings are read while Settings is open too, not only the popover.

### Fixed

- On another machine's page, jobs this Mac has not seen have colours of their own. All had the first.
- After a stopped update, the command to run in Terminal is shown, and stays until an update goes
  through.
- The outside list says when Other is not drawn in the bar.
- Docker Desktop without a running process has no row of 0.0 GiB that offers to quit it.
- The custom reserve's tip on another machine names that machine's slider, not this Mac's.

## v0.4.3 (2026-12-24)

### Added

- Stop, beside "Updating … with Homebrew…", interrupts a `brew upgrade` that hangs, once confirmed, and
  Update can be pressed again. Until now only quitting the app gave Update back. An upgrade that
  finishes all the same is reported as an update, and the app says so when the menu bar's own update
  was left out.

### Fixed

- The question before Quit says that only the named app is asked to quit, when other apps run in its
  group and are counted in its size.
- The question before quitting Docker Desktop says that a robosled job may be using it also when no
  running job is marked as container work.
- "enough alone" in the outside list now reads "may be enough": an app's memory in RAM is an estimate.
- A machine's line counts a queued job in a state the app does not know as waiting, as the menu bar
  icon does.

## v0.4.2 (2026-12-23)

### Removed

- The app no longer recommends Docker VMM, as files that containers append to in shared folders can be
  damaged on it ([docker/desktop-feedback#839](https://github.com/docker/desktop-feedback/issues/839)).

### Fixed

- An app of the outside list that does not take the request to quit, or to force quit, now says "did
  not quit" under its name, and Quit is offered again at once. It read "Quitting…".
- "Quitting…" and "Force Quit…" no longer pass to a new app that got the pid of one that quit.
- VoiceOver reads the memory bar: each part's name and size, the open blocks' zones among them.
- Update upgrades the app with Homebrew only when the running copy is the one Homebrew installed. It
  took any app in a folder named Applications for that one.
- When the updated app does not reopen by itself, the old one stays and says so. It quit all the same.
- An update that fails says why also when brew could not start, and a brew left by an earlier app no
  longer writes into the new one's log.
- For a robosled that neither Homebrew nor `install.sh` put in place, Update names its path and links
  to its release page. The `brew install` it showed would have left that robosled in use.
- The reserve slider in Settings says why a change was refused, writes a move made during another
  write also when that one is refused, and follows a reserve set in Terminal.
- VoiceOver reads the reserve slider's percent and size.
- A running job with two marks, such as "next to stop" and "stopped once", keeps its name and its
  whole Stop button: the marks go on a line below the name.
- Docker keeps its own part of the bar, legend item and figure when Docker Desktop's VM runs on Apple
  Virtualization or QEMU, which robosled does not read: the app takes what the VM has in RAM
  from the process table. It was counted in outside.
- The Docker block reads Docker only while the popover is open, not for the timeline, and no longer
  draws an old reading as current after the Mac's clock was set back.
- The Docker block names "Apple Virtualization framework" as Docker's settings do, and no longer says
  that the VM's process was not found when robosled found two.
- The outside list offers Force Quit once to the keyboard and VoiceOver, not twice.
- On another machine, another user's copy of an app is not counted in your app's row, and the bar
  opens the outside block also when its reading failed, to say why.
- What an app of the outside list has in RAM counts less of the memory its processes share more than
  once. It is still an estimate, so the list says "about" what quitting apps frees, not "at least".
- After an action on another machine, its job reads "Cancelling on …" until the action fails or a read
  made after it ends. A reading already under way could show the job as it was before.
- On another machine, the outside list says what its largest apps have in RAM, not what quitting them
  frees or which is enough alone, as nothing quits from here; on Linux it no longer names a compressor.
- Settings shows "local build" for an app built without a version.
- A job's row no longer grows when the pointer shows its Stop or Cancel, which moved the rows below.
- Update no longer reopens the app when the one on disk is not newer, and links to the release page
  for a robosled put under Homebrew's folder by hand.
- What Update said, such as the command to run in Terminal, now goes once that release is
  installed. It stayed under the header until the app quit, as with nothing newer there is no
  Update to press again.

## v0.4.1 (2026-12-16)

### Added

- When Docker Desktop's VM runs on Apple Virtualization or QEMU, which robosled does not read, the
  Docker block says so and recommends Docker VMM, with where Docker Desktop's setting is. The app
  tells the backend from the VM's program in Docker's coalition of the process table, and never
  changes Docker's settings.

### Fixed

- The Docker block no longer reads "On the Mac 9.2 GiB of a 8.0 GiB VM": past the VM's size it says
  "On the Mac 9.2 GiB, more than its 8.0 GiB VM".
- Update no longer stops `brew upgrade` after 15 minutes: it waits for brew for up to a week.
  brew writes to a file in the app's caches instead of to the app, so quitting the app while it runs
  no longer ends it partway.
- For an app installed from the release's zip, Update links to the latest release instead of
  showing `brew install --cask`, which refuses an app Homebrew did not install.
- When Homebrew has no newer release yet, Update offers `brew update`, as Homebrew reads its taps
  about once a day.
- An app's Quit in the outside list, shown on hover, is also reached with the keyboard (the row
  takes focus; Return or Space) and is a VoiceOver action, as Force Quit is.
- The timeline's Live label is no longer cut at the window's edge.
- In the light appearance, free for robosled on the memory bar and its legend is a deeper green,
  at least 3:1 against the popover; the pale green was barely seen. The dark appearance's is unchanged.

## v0.4.0 (2026-12-15)

### Added

- Update checks. Once a day, at launch when the last check is a day old, and an hour after a check
  that failed, the app asks api.github.com for the latest releases of robosled and of itself;
  Settings, Updates, has "Check for updates daily" (on by default), "Check now", and what the last
  check found or why it failed. When one is newer, the popover and Settings say "Update available:
  robosled 1.1.0, menu bar 0.5.0" with an Update button. It upgrades with Homebrew what Homebrew
  installed, robosled first and then the app, which keeps running while brew replaces it and
  restarts once the version changed; when the tap does not have the release yet it says so. For
  anything else it shows the command to run, with a Copy button. The Homebrew command that
  Settings showed to copy is gone.

### Changed

- The app is Robosled: `Robosled.app`, bundle identifier `io.github.robosled.menubar`, installed
  with `brew install --cask robosled/tap/robosled-menubar`. It runs the `robosled` command, found in
  `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin` or on `PATH` here, and on the remote `PATH`,
  in `/opt/homebrew/bin` or in `~/.local/bin` over ssh, and no longer looks for `coreslot`.
  `ROBOSLED_STATE_DIR` and `~/.config/robosled/config.toml` replace the former names.
- Settings start afresh under the new identifier: a chosen binary, state directory and the list of
  machines are not carried over from the coreslot menu bar, and launch at login is off until it is
  turned on again.
- The menu bar icon is Robosled's head. Its screen shows eyes while nothing runs, the running count
  while jobs run (two digits at most: above 99 it shows 99), and "!" under memory pressure. When
  robosled cannot be read, the eyes close and the whole icon is drawn at 45 %. The antenna stands up
  while nothing runs and bends back while jobs run or memory is short. Waiting commands stand beside
  the head as parcels, one each, four at most. The icon is 22 pt wide in every state, so the menu
  bar does not shift when a queue appears. Its label gives the full counts: "Robosled: 12 running, 2
  waiting". The app's own icon, in Finder and Login Items, is the head with its eyes.

### Removed

- The "Show the number of waiting jobs in the menu bar" setting and the number beside the icon:
  the parcels show the queue.

### Fixed

- Settings no longer opens as tall as all its sections, past the bottom of a small screen. It
  opens at 480 × 600 points, which fits a 13-inch MacBook Air and a 1280 × 800 screen, resizes
  freely, and its sections scroll inside it.

## v0.3.1 (2026-12-09)

### Changed

- One rule for hatching: what coreslot does not manage is hatched (outside, Docker and the custom
  reserve); coreslot's use, what its jobs reserve and free memory are flat. What the jobs reserve
  is a lighter indigo than their use, orange under a shortfall.
- Hatching is broad bands rising left to right, each half the part's height wide, in two close
  tones of the part's colour, where it was thin strokes: on the memory bar and its swatches,
  Docker's bar, the timeline and the popover's recent strip.
- Two parts side by side on the memory bar, Docker's bar, the timeline and the recent strip are
  parted by a clear 1 pt gap, cut from the wider of the two, so a part under 2 pt still shows.
- While the outside or the Docker block is closed, its part of the bar is one part in the colour
  of its legend item, outside's grey or Docker's blue-grey; open, it shows its apps or
  containers. Compressed memory's legend item shows while outside is open.
- The bar runs outside, Docker, coreslot's jobs, the custom reserve, then free memory, and the
  legend in the same order, one item each, its swatch first, in lower case: "coreslot used 9.2
  GiB", "coreslot reserved 3.0 GiB", "custom reserve 12.0 GiB", "free for coreslot 4.6 GiB". The
  line above the bar reads "free for coreslot" too.
- The reserve is the custom reserve: so named in the legend, under the pointer and in the line
  under the bar, with how to set it under the pointer. Past what is free, its item says both
  figures: "custom reserve 9.4 of 12.0 GiB".
- Free memory's green is light in the dark appearance too, as is the custom reserve's hatched grey.

## v0.3.0 (2026-12-09)

### Added

- Keep free for you: a slider in Settings, 0–100 % of this Mac's memory, through
  `coreslot memory <N>%`, and Reserved for you in the popover (coreslot 0.17 or later; an older
  one shows neither).
- Under Reserved for you, while the reserve is above what is available: "Above the 9.4 GiB
  available, so nothing new starts."

### Changed

- The bar's legend no longer lists the reserve; its part of the bar names it under the pointer,
  as "Reserved for you 12.0 GiB" (with an older coreslot, as the legend did).
- The jobs' shortfall warning reads "Jobs hold 2.1 GiB more than is free".

## v0.2.3 (2026-12-02)

### Changed

- Apple's system colours only, split in two. The jobs have blue, purple, pink and yellow, solid,
  and nothing else in the app uses them. Everything else on the bar is hatched with one hatching,
  strokes rising left to right: outside coreslot's four largest apps in cyan, mint, green and
  brown, Other in grey, Docker's four largest containers in the same colours and its VM in grey,
  compressed memory in a darker grey (lighter in the dark), and what coreslot and the jobs reserve
  beyond use as before. Compressed memory's falling strokes are gone. Free memory and the reserve stay plain.
- The timeline's "Why they wait" strip is hatched as all waiting is, and its reasons, the waiting
  chips and the badges take colours no job has: cyan for waiting in line, red for memory
  pressure, brown for a restart, green for memory outside coreslot growing. The "stopped" badge
  is grey and "started now" cyan; the header's "tight" dot is orange.
- A job takes the next colour in turn that no running or waiting job shows, when it first
  appears and again when it starts anew to find its colour taken; its earlier runs on the
  timeline take the new colour. Up to four jobs at once never share one.
- Outside coreslot names its four largest apps, not five; the rest is Other. Docker's bar names
  its four largest containers; a fifth is drawn with the VM itself. Orange means memory is short
  or tight; no app, zone or job uses it.
- A closed block's parts on the bar are no longer faded: they are hatched as when it is open.

## v0.2.2 (2026-12-02)

### Fixed

- The popover no longer turns see-through while the pointer is on the memory bar. The label under
  the bar was drawn on a material, which made the menu bar window's glass clear; it is opaque now.

### Changed

- Compressed memory is hatched instead of dotted, on the bar, its legend item and the outside
  rows: grey strokes falling left to right, apart from coreslot's reserve, whose strokes rise in its
  own colour.

## v0.2.1 (2026-12-02)

### Added

- Another machine's detail has its own outside block: its apps, Other and your other processes,
  read with `ps` over `ssh` once a minute while that machine is shown; when `ps` cannot be read there, the
  block says so instead of showing an old list. `ps` gives what is in RAM
  only, so there is no compressed memory or compressor zone there, and nothing quits from here.
- Settings show this app's version, and the Homebrew command that updates it, if it was installed
  with Homebrew, with a Copy button.

### Changed

- The bar's outside part ends its five largest with Other, in a plum hue of its own: the apps past
  the five, your other processes when they are not among them, and system and other users. In the
  outside block, Other is one row with its size and bar; open, it lists its apps, with Quit, your
  other processes and system and other users. When the compressor could not be read, that last
  part holds the compressor's RAM too and is named "System, other users and the compressor".
- A bar part's name and size show under the bar as soon as the pointer is on it, and stay until it
  leaves; every part has one, the free and reserve parts their legend item's words.
- Free for new commands is light green and the reserve a darker grey, no longer two near-identical
  greys. Holding the mouse down on either legend item lights its part of the bar.
- The memory bar's compressor zone is dotted, darker than outside's plain rest, and has a legend
  item after outside's: "of it compressed 21.5 GiB, holding 48.6 GiB". A click on it opens the
  outside block, as outside's item does. When the jobs compress heavily and the compressor takes
  more RAM than the outside part, its zone is cut to that part, and the item, its hover and the
  outside block's line say so: "compressed 21.5 GiB, holding 48.6 GiB, not all of it outside".
- The swap line says what swap is: "Swap: 20.1 GiB on disk, compressed memory that did not fit in
  RAM".
- Each row of the outside block, and the person's other processes, has a two-tone bar: its memory
  in RAM in its zone's hue, then its compressed memory dotted, all rows on one scale. An app's
  compressed figure is now the one Activity Monitor's Compressed Memory column shows, read per
  process for the person's own processes, instead of its footprint less its RAM, which counted
  graphics memory as compressed. It includes what of it is in swap: macOS does not say per app
  what is in the compressor's RAM and what is on disk.

## v0.2.0 (2026-12-01)

### Added

- Machines: `ssh` hosts listed in Settings are read while the popover is open, each shown as a
  line with its level, a small memory bar and its counts, or why it could not be read. A click
  shows that machine's bar, jobs and watchdog, with the same actions over `ssh`, one at a time
  per machine, disabled while its reading is over a minute old. An action whose connection drops
  after it was sent says it may have happened and reads the machine again; it is never retried.
- Running rows show used, peak and reserved memory, badges and the time since the job started;
  the reserve can be set from the row (`coreslot trim --to`). Waiting rows show their reason as a
  chip and can be reordered by drag, started now, marked quiet or do-not-stop.
- The memory bar shows coreslot as one block, split by job on a click. Its outside and Docker
  parts are drawn in zones of what they are made of, each in a muted hue of its family: outside's
  around grey, Docker's around blue. Outside: the five largest apps or process groups by memory
  in RAM, then the RAM the compressor occupies, then a plain rest. Docker: the five largest
  containers, then the VM itself. The zones are faint while their block is closed and clear while
  it is open, and the rows of an open block carry the same colours. A zone's name and size show
  under the pointer. The watchdog line has a switch.
- The memory header says it counts RAM ("41.6 GiB of 48 GiB RAM in use"). Swap is on disk, never
  on the bar: while it is used, one line under the legend says "Swap on disk: 20.1 GiB (not
  counted in RAM above)".
- Outside coreslot, a block of its own, closed by default: one line with its size and, when the
  next job does not fit, how short it is ("Outside coreslot 39.3 GiB · 9.9 GiB short"). Open, it
  lists what outside is made of, against the next job's shortfall, with Quit for apps behind a
  confirmation. Each app shows its size as Activity Monitor does, and what of it is in RAM and
  what is compressed or in swap; what quitting would free is counted from what is in RAM, as "at
  least". The list is read off the main thread while the popover is open, every 5 s, and never
  while it is closed.
- A Docker block, closed by default: one line with what Docker Desktop's VM takes of the Mac, or
  Docker's state in words when there is no figure. Open, its bar shows what of that is
  containers, what is the VM itself (Linux's file cache and memory not yet given back to the
  Mac), and what the VM may still take; then the memory Docker estimates is free in it, and every
  container, the largest first.
  It is read from `coreslot status --json --docker` at most once in 30 s, only while the popover
  or the timeline is open, and needs no `docker` on the app's `PATH`. It says why when no Docker
  Desktop VM on the Apple hypervisor runs (Docker VMM, OrbStack and Colima are not read), when
  another engine runs, or when coreslot could not read Docker. A reading older than a minute is
  not drawn. The block is absent with Docker reading turned off and with a coreslot that does not
  know `--docker`, which is not asked again until its file changes.
- The outside and Docker blocks open and close from their line, from their part of the bar and
  from their legend item, all the same state, and slide open and closed (at once under Reduce
  Motion). Opened from the bar, a block scrolls into view. Both close with the popover.
- The popover is no taller than its screen: past that, everything between the header and the
  footer scrolls, and long lists scroll inside themselves.

### Changed

- The popover's memory says what is free for new commands beside the memory it is taken from,
  on a line of its own: "2.4 GiB free for new commands of 15.2 GiB available". The available
  memory is coreslot's headroom, what macOS can hand out now without paging, which is the
  machine's memory less the memory in use shown above it. coreslot's reserve and what its running
  commands may still grow into (set aside) come off it before anything is free for a new command,
  so a machine that looks half empty in a memory monitor can have nothing free for one. The
  legend names its free part "free for new commands" too.

### Fixed

- A command's result no longer waits for a process it left behind with its output open, such as
  an `ssh` connection master: it arrives once the command has exited and everything it wrote has
  been read.

## v0.1.1 (2026-11-13)

### Added

- The app's own log in the macOS unified log, subsystem `io.github.core-slot.menubar`: changes in
  what coreslot reports, the coreslot found, each cancel and stop and its outcome, errors reading
  the record, and the choices made in Settings. The README's Diagnostics section has the command
  that reads it.
- Stop and Withdraw without a pointer: a row that offers one also has it as its accessibility
  action and as an item in its context menu.
- `SECURITY.md`: how to report a vulnerability, and what the stop control checks and does not
  defend against.
- README sections on verifying the download and on uninstalling.

### Fixed

- Polling: a coreslot missing at one poll no longer leaves a second poller running for the life of
  the app, and a coreslot replaced or overwritten in place has its version read again.
- A coreslot whose version line lists several protocol formats no longer reads as not found.
- A request withdrawn in a terminal, or before the app was relaunched, shows "Cancel requested"
  as one withdrawn from the popover does: the app reads coreslot's pending cancels.
- The timeline says "past its usual time" and "no estimate" as the popover does, draws no start
  for an expected wait of 0, draws a run that went ahead when its wait timed out (`--on-timeout run`)
  as running from then, and leaves out pass-through runs.
- The release build no longer carries the debug map with the local build paths, and the release
  script refuses a build that carries a debug map, a local path or a debug hook (debug hooks were
  never in a release build).

## v0.1.0 (2026-11-13)

The first release: a menu bar view of one machine's coreslot, for macOS 26 or later on Apple silicon,
with coreslot 0.8.0 or later.

### Added

- The menu bar item, in one slot: a glyph that shows whether coreslot is idle, running, queueing,
  short of memory or unavailable.
- The popover:
  - running commands with their memory and expected finish;
  - waiting requests in queue order, with why each waits and when the first is expected to start;
  - the machine's memory split into coreslot's commands, their set-aside growth, everything outside
    coreslot, free memory and coreslot's reserve.
- Withdrawing a waiting request, and stopping a running command, each after a confirmation. The stop
  check is anchored in the process's own executable and start time, and the confirmation shows its
  real command line.
- A timeline window of the last minutes to hours: memory, runs and waits from coreslot's telemetry.
- Settings: the coreslot binary, a state directory for development, and launch at login.
- A signed, notarised and stapled build, installed as the `coreslot-menubar` cask from
  `core-slot/tap`.
