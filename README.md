# robosled-menubar

[![CI](https://github.com/robosled/robosled-menubar/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/robosled/robosled-menubar/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/robosled/robosled-menubar?sort=semver)](https://github.com/robosled/robosled-menubar/releases/latest)
[![runs on: macOS 26+ · Apple silicon](https://img.shields.io/badge/runs%20on-macOS%2026%2B%20%C2%B7%20Apple%20silicon-blue)](#requirements)
[![notarised: Developer ID](https://img.shields.io/badge/notarised-Developer%20ID-blue)](#verify-the-download)
[![License: MIT](https://img.shields.io/github/license/robosled/robosled-menubar)](LICENSE)

![Robosled: a hooded robot with a stopwatch drives a sled loaded with build jobs, pulled by a server, a laptop and a tiny machine.](docs/img/header.svg)

robosled-menubar shows, in the macOS menu bar, what [robosled](https://github.com/robosled/robosled)
runs and queues and where the Mac's memory goes, for people who run several coding agents' builds
and tests through robosled, the memory-aware queue.

<img src="docs/img/popover.png" width="440" alt="The robosled popover under its menu bar icon: 37 GiB of 48 GiB RAM in use, and a memory bar split into outside robosled 34.2 GiB, Docker 2.8 GiB, robosled reserved 8.0 GiB and free for robosled 3.0 GiB; the watchdog allowed to stop a job; three running jobs, pytest, go test and tsc, each with its used, peak and reserved memory and run time; two waiting jobs in order, e2e that needs 6 GiB with 2.9 GiB free and xcodebuild that waits its turn; the Outside robosled and Docker rows; and the last 30 minutes as a timeline.">

What robosled itself does, in about 30 s:

![Animated explainer, about 30 s, with illustrative machines and numbers: eight agents on a 24 GB Mac hand their test runs to Robosled; a run starts on this Mac when its memory fits, and otherwise waits here first; while it waits, a label opted in as "anywhere" is offered to a Mac mini, a Linux box and a Windows PC (WSL2), and another machine takes it only if it has the program it needs and room; labels stay local by default, so e2e waits on this Mac; a short run that ends before the head of the line could start goes first; the watchdog, on by default, stops a new run that grows far past its reservation while swap fills, and it runs again from its place in line; a higher reserve sends new runs to the other machines.](https://raw.githubusercontent.com/robosled/robosled/main/docs/img/explainer.gif)

The longer explainer (68 s), with the peer pool, the custom reserve and this menu bar app, is
[on YouTube](https://youtu.be/mtUuQ9Q42r4).

robosled has no daemon and no window of its own. This app watches one machine's robosled from the
menu bar and shows:

- what runs now, how much memory each command uses, its peak and its reserve, and for how long it
  has run;
- what waits, in queue order, and why each one waits;
- where the machine's memory is: everything outside robosled and what it is made of, Docker's VM,
  robosled's commands and what they reserve beyond their use, the custom reserve kept free for
  you, and what is free for robosled;
- whether the watchdog may stop a command, and which it would stop first;
- other machines, read over `ssh`;
- the last minutes to hours as a timeline.

The memory bar counts RAM. What robosled manages is flat: each job in a colour of its own, what
the jobs reserve and free memory; what it does not, outside, Docker and the custom reserve, is
hatched in colours no job uses. Outside robosled it shows the four largest apps, then Other, then
the RAM macOS's compressor occupies;
open, the outside block gives each app a bar of its memory in RAM and its compressed memory, the
figure Activity Monitor's Compressed Memory column shows. That figure includes what of it is in
swap, as macOS does not say per app what is in RAM and what is on disk; swap itself is a line
under the bar.

Docker's VM comes from `robosled status --docker`, which reads it on
Docker Desktop's Docker VMM backend only. From menu bar app 0.4.1, when the process table shows
Docker Desktop's VM on another backend, Apple Virtualization or QEMU, the Docker block says so. The app tells
the backend by the VM's program among the processes in Docker Desktop's resource coalitions, as
macOS groups an app's processes: `com.docker.sailor` is Docker VMM,
`com.apple.Virtualization.VirtualMachine` Apple Virtualization, and `qemu-system-…` QEMU. A Docker
Desktop whose VM runs under another name, as older releases' Docker VMM may, is not told.

From 0.4.2 Docker keeps its own part of the bar on those backends too: what the VM has in RAM, from
the process table, as outside's parts are counted; its compressed pages are in the compressor's part.
On Docker VMM the part is the VM's footprint, as robosled gives it, which counts compressed pages at
full size. Another program's VM, such as Lima's or UTM's, is never taken for Docker's: it stays in
outside, as do two VMs in Docker's coalitions, which cannot be told apart.

On Apple Virtualization the VM keeps its peak: in our measurement on a 16 GiB MacBook Air with Docker
Engine 29.9.3 it held 10,885 MiB both before and after the container was removed. The app never
changes Docker's settings.

From the popover it can withdraw, reorder, start now, mark and stop jobs, set a running job's
reserve, switch the watchdog, and quit an app outside robosled, each through robosled's own
commands, and the same on another machine. Withdrawing, stopping and quitting always ask first.

Settings has one slider, **Keep free for you**: the share of this Mac's memory, 0–100 % and 0 by
default, that robosled leaves to you, written with `robosled memory <N>%`. Under it, what
everything outside robosled uses now and how much that leaves. Raising it stops no running job;
new ones wait. The popover shows it as **Custom reserve**.

The app never writes into robosled's state directory. Its one network connection of its own is the
update check below; otherwise it runs the `robosled` binary it found, `shuntman` where this Mac has
it, for other machines `/usr/bin/ssh`, and `brew` when you press Update. Every number it
shows is one robosled reports, or is marked as a forecast, except what outside robosled is made
of, which the app reads from this Mac's process table, and from `ps` on another machine.

## Other machines

Settings, Machines, lists `ssh` host names, none by default. While the popover or Settings is
visible each is read at most every 30 s with `ssh -o BatchMode=yes -o ConnectTimeout=5 … <host>
'robosled status --json'`, and a click on its line shows that machine with the same actions. While a
machine is shown, what outside robosled is made of there is read once a minute with
`ssh … <host> 'id -u; ps ax -o pid=,ppid=,uid=,rss=,comm='`: what each app has in RAM, as `ps`
gives no compressed or swapped memory.

With [shuntman](https://github.com/shuntman/shuntman) on this Mac, drag the machines of the popover,
or use Move up and Move down in a row's menu, into the order CI jobs go to them: a new job goes to the
first one that is awake, has room and can run it, so a job tied to an architecture goes to the first
machine of that one. Other runs stay where they start, unless you let their command
[run on your other machines](https://github.com/robosled/robosled#run-on-your-other-machines-a-peer-pool-over-ssh);
of several that would take it, the first in this order gets it. Awake is what shuntman's pool sees,
not `ssh`. A machine that is asleep or off is grey below a line, with the place it returns to; a drop
stores the list as shown, so it then comes after the awake ones. Without shuntman, or with one too old
to list the pool's machines, nothing can be dragged.

Under each host in Settings, **Keep free** sets its reserve with `robosled memory <N>%` there. It
counts the memory of the system robosled runs in (in WSL2 Linux's, not Windows'), holds back only
what your user there starts through robosled, and stops no running job. Each host needs:

- key login without a prompt: `BatchMode` never asks for a password or accepts an unknown host
  key, so log in once with `ssh <host>` in Terminal first;
- robosled on its `PATH`, or in `/opt/homebrew/bin` or `~/.local/bin` there; an older one is read, and
  says "update it" to an action it does not know.

## Requirements

- macOS 26 or later, on Apple silicon.
- robosled 1.0.0 or later.

The app finds `robosled` in `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin` and then on its
own `PATH`. In Settings it can be pointed at another binary, and, for development, at another state
directory, which it passes to robosled as `ROBOSLED_STATE_DIR`. Launch at login is a setting, off
by default, offered once the app runs from `/Applications`.

## Limits: what it does not do

- It needs robosled. It shows robosled's queue and memory and acts only through robosled's
  commands; without a robosled it has nothing to show.
- macOS 26 or later on Apple silicon only: the release is built for arm64 and declares macOS 26 as
  its minimum. There is no app for Linux or Windows; a Linux machine can be watched from the Mac
  over `ssh` (see [Other machines](#other-machines)).
- Memory only. It shows no CPU, network, disk, battery or temperature readings; the one CPU fact
  is robosled's own, a job marked idle once it has used next to no CPU for 30 minutes.
- Docker's VM is read only on Docker Desktop's Docker VMM backend: on
  Apple Virtualization or QEMU the Docker block gives what the VM has in RAM and compressed, without
  the VM's own size or its containers. OrbStack and Colima are not read.
- What an app has in RAM is an estimate: memory that its processes share can count in more than one of
  them, the more so while the Mac compresses memory.
- On another machine, what outside robosled is made of is what `ps` gives: memory in RAM only, no
  compressed or swapped memory; on Linux, processes are listed by name, not grouped into apps.
- It frees no memory by itself and changes no setting of Docker. Its only mark on macOS's settings
  is the Login Items entry, when you turn launch at login on. Quitting an app outside robosled and
  stopping a job happen only when you press them, and ask first.

## Install

From the Homebrew tap, robosled first and then the app, which is signed with a Developer ID and
notarised by Apple:

```sh
brew install robosled/tap/robosled
brew install --cask robosled/tap/robosled-menubar
```

The cask does not install robosled, so an existing robosled (for example in `~/.local/bin`) is the
one the app uses. To build from source, see [CONTRIBUTING.md](CONTRIBUTING.md).

## Updates

Once a day, at launch when the last check is a day old, an hour after a check that failed, and
when you press "Check now", the app asks api.github.com for the latest release of robosled/robosled
and robosled/robosled-menubar, without an account, and compares it with the robosled it uses and
its own version. When one is newer, the popover and Settings, Updates, say "Update available" with
an Update button:

- What Homebrew installed (the robosled in use under brew's prefix, the app its cask put in
  place) is upgraded with `brew upgrade --formula robosled/tap/robosled` and
  `brew upgrade --cask robosled/tap/robosled-menubar`. The app keeps running while brew replaces
  it, and restarts once the installed version changed. When the tap does not have the release yet,
  the app says so, changes nothing, and offers `brew update`: Homebrew reads its taps about once a
  day. The app waits for brew for up to a week; Stop, beside what it is doing, interrupts brew as
  Ctrl-C does, once you confirm. brew writes to
  `~/Library/Caches/io.github.robosled.menubar/brew-upgrade.log`, not to the app, so quitting the
  app does not stop it; the app then does not say how it ended.
- For anything else the button runs nothing. For robosled it shows the command to run, with a Copy
  button: `install.sh` for a robosled in `~/.local/bin`. For a robosled anywhere else, and for the app
  installed from the release's zip, it links to the latest release.

GitHub's answer only decides what is shown; no part of it reaches a command or a path, and what is
installed is the tap's formula or cask, whose checksum Homebrew checks. To stop the daily check,
turn off "Check for updates daily" in Settings, Updates; the app then contacts GitHub only when you
press "Check now", and `brew` downloads only when you press Update.

## Verify the download

The release's sha256 is shown beside `robosled-menubar-VERSION.zip` on its release page, and the
cask carries the same value, which Homebrew checks when it installs. For a zip downloaded by hand,
compare it with:

```sh
shasum -a 256 robosled-menubar-VERSION.zip
```

Once the app is in `/Applications`, check that macOS accepts it as notarised:

```sh
spctl -a -vv /Applications/Robosled.app
```

It should say `accepted` and `source=Notarized Developer ID`.

## Uninstall

```sh
brew uninstall --cask robosled-menubar
```

This quits the app and removes it. With `--zap` (`brew uninstall --zap --cask robosled-menubar`)
its preferences and saved window state go too. If launch at login was on, its entry may stay in
System Settings → General → Login Items; remove it there. robosled itself stays installed.

## Diagnostics

The app keeps its own log in the macOS unified log, which the system bounds and keeps; it writes
no file of its own. When the app showed or did something unexpected, read the last day with
`/usr/bin/log` (in zsh, macOS's default shell, a bare `log` is zsh's own builtin and fails):

```sh
/usr/bin/log show --predicate 'subsystem == "io.github.robosled.menubar"' --last 1d --style compact
```

It logs changes, never every poll, in four categories:

- `status`: the robosled found, changed or lost, with its path, and its version when found; each
  change in what `robosled status --json` gave: a document, notices only, or a problem in the
  popover's words, which give the exit status or system error of a failed `status` (a state error,
  exit 3, gives none); and each notice as it appears and as it clears (degraded and its reason,
  format not understood, config error, an older robosled, another schema).
- `actions`: each cancel asked, not asked (no robosled, or another action in flight), declined,
  requested, refused (with what `status` then gave) or failed, with the ticket. Each stop asked, not
  asked, declined, not sent and why, or `SIGTERM` sent or failed with its errno, with a pid and a
  start time from one read: the check that ended the stop, or the read right before the signal (the
  pid that check or read was given, and `unknown` for the start time when the process could not be
  read), and the hold.
- `telemetry`: an error reading the telemetry or the run log, by stream (`samples`, `events`,
  `runs`) and errno, once while it lasts and once when it ends; choosing another robosled or state
  directory starts afresh, so an error that outlasts the change is logged again.
- `settings`: the robosled and the state directory chosen, by path, and launch at login turned on
  or off, with the status the system then reports and its error, if any.

Failures are logged as errors, everything else as notices. A process's arguments are never logged.
Text from the state directory, such as hold and ticket names (which carry part of a label) and
reasons, is logged with its control and invisible characters escaped, after the app's own facts, so
the system's cut of a long line takes the name, not the facts. For robosled's own side, run
`robosled doctor`.

## How it compares

As of 0.4.3 (December 2026):

- **Activity Monitor**, built into macOS, lists every process with its memory and compressed
  memory, and has CPU, energy, disk and network tabs. It does not know robosled's jobs: what waits
  and why, what each job reserves, or which job the watchdog would stop. robosled-menubar shows
  memory only, from the menu bar, split the way robosled sees it, and its per-app compressed
  memory is the figure Activity Monitor's Compressed Memory column shows. For anything other than
  memory, or for one process among all of them, Activity Monitor is the better tool.
- **General menu bar system monitors** show system-wide CPU, memory, network, disk and sensor
  readings. They do not read robosled's queue and cannot stop, reorder or start a job. Without
  robosled, or for those other readings, one of them is the better choice.
- **`robosled status`** in a terminal gives the same queue as text, once per call. The app keeps it
  live, adds what outside robosled is made of and the timeline, and puts robosled's actions one
  click away.

## FAQ

### How do I see which app is using my Mac's memory from the menu bar?

Open the popover. With robosled installed, the Outside robosled block lists the four largest apps,
then Other, then the RAM macOS's compressor occupies; opened, it shows each app's memory in RAM and
its compressed memory. See [the top of this README](#robosled-menubar).

### Does it work without robosled?

No. The app is robosled's front end: it reads `robosled status --json` and acts through robosled's
own commands. Install robosled first (`brew install robosled/tap/robosled`); the app needs 1.0.0 or
later. See [Requirements](#requirements).

### Does it show swap and compressed memory?

Yes. Swap is a line under the memory bar, the RAM macOS's compressor occupies is part of the
outside robosled block, after its apps, and each app outside robosled shows its compressed memory,
which includes what of it is in swap, as macOS does not say per app what is in RAM and what is on
disk.

### Why does my Mac freeze when several coding agents run builds or tests at once?

Usually because their commands together need more memory than the Mac has, and macOS compresses
and swaps until everything slows down. robosled starts each command only when the memory that
command needed before is free, and this app shows what runs, what waits and why. See
[robosled](https://github.com/robosled/robosled).

### How much memory is Docker Desktop's VM using on my Mac?

On Docker Desktop's Docker VMM backend, the Docker block shows how much of the VM is on the Mac and
the VM's size, as robosled reads them. On Apple Virtualization or QEMU it shows how much of the
VM is in RAM and how much compressed, without its containers.
The app never changes Docker's settings.

### Can I watch other Macs or Linux machines?

Yes, over `ssh`. List the host names in Settings, Machines; each needs key login without a prompt
and robosled on it. An older robosled there is still
read, and says "update it" to an action it does not know. See [Other machines](#other-machines).

### Can I stop, reorder or start jobs from the menu bar?

Yes. From the popover you can withdraw, reorder, start now, mark and stop jobs, set a running job's
reserve and switch the watchdog, here or on another machine, each through robosled's own commands.
Withdrawing, stopping and quitting an app always ask first.

### Does it send anything over the network?

Only the update check: once a day it asks api.github.com, without an account, for the latest
releases of robosled and of the app. Turn off "Check for updates daily" in Settings, Updates, to
stop it. `brew` downloads only when you press Update, and other machines are read over your own
`ssh`. See [Updates](#updates).

### Does it run on Intel Macs or on macOS before 26?

No. It needs macOS 26 or later on Apple silicon. A machine you watch over `ssh` needs robosled,
which ships for Apple silicon Macs and for Linux on x86_64 and arm64, so an Intel Mac cannot be
watched either.

## License

MIT, see [LICENSE](LICENSE).
