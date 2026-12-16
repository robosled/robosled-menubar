# robosled-menubar

A macOS menu bar app for [robosled](https://github.com/robosled/robosled).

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

Docker's VM comes from `robosled status --docker`, which in robosled 0.15 and later reads it on
Docker Desktop's Docker VMM backend only. From menu bar app 0.4.1, when the process table shows
Docker Desktop's VM on another backend, Apple Virtualization or QEMU, the Docker block says so and
recommends Docker VMM (in Docker Desktop: Settings, General, Virtual Machine Manager). The app tells
the backend by the VM's program among the processes in Docker Desktop's resource coalitions, as
macOS groups an app's processes: `com.docker.sailor` is Docker VMM,
`com.apple.Virtualization.VirtualMachine` Apple Virtualization, and `qemu-system-…` QEMU. A Docker
Desktop whose VM runs under another name, as older releases' Docker VMM may, gets no recommendation.
Docker VMM gives memory back to the Mac soon after containers end, and Apple Virtualization keeps its peak: in our
measurement on a 16 GiB MacBook Air with Docker Engine 29.9.3, after the container was removed the
VM went from 9,399 to 3,283 MiB within 8 s on Docker VMM, and from 10,885 to 10,885 MiB on Apple
Virtualization. The app never changes Docker's settings.

From the popover it can withdraw, reorder, start now, mark and stop jobs, set a running job's
reserve, switch the watchdog, and quit an app outside robosled, each through robosled's own
commands, and the same on another machine. Withdrawing, stopping and quitting always ask first.

Settings has one slider, **Keep free for you**: the share of this Mac's memory, 0–100 % and 0 by
default, that robosled leaves to you, written with `robosled memory <N>%`. Under it, what
everything outside robosled uses now and how much that leaves. Raising it stops no running job;
new ones wait. The popover shows it as **Custom reserve**. A robosled before 0.17 shows neither.

The app never writes into robosled's state directory. Its one network connection of its own is the
update check below; otherwise it runs the `robosled` binary it found, for other machines
`/usr/bin/ssh`, and `brew` when you press Update. Every number it
shows is one robosled reports, or is marked as a forecast, except what outside robosled is made
of, which the app reads from this Mac's process table, and from `ps` on another machine.

## Other machines

Settings, Machines, lists `ssh` host names, none by default. While the popover is open each is read
at most every 30 s with `ssh -o BatchMode=yes -o ConnectTimeout=5 … <host> 'robosled status
--json'`, and a click on its line shows that machine with the same actions. While a machine is
shown, what outside robosled is made of there is read once a minute with
`ssh … <host> 'id -u; ps ax -o pid=,ppid=,uid=,rss=,comm='`: what each app has in RAM, as `ps`
gives no compressed or swapped memory. Each host needs:

- key login without a prompt: `BatchMode` never asks for a password or accepts an unknown host
  key, so log in once with `ssh <host>` in Terminal first;
- robosled 0.14 or later on its `PATH`, or in `/opt/homebrew/bin` or `~/.local/bin` there; an
  older one is read, and says "update it" to an action it does not know.

## Requirements

- macOS 26 or later, on Apple silicon.
- robosled 0.8.0 or later. With an older robosled the app says so and shows what that release's
  `status --json` gives. Setting a running job's reserve and stopping a job need robosled 0.14:
  an older one refuses them, and the app says "update it".

The app finds `robosled` in `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin` and then on its
own `PATH`. In Settings it can be pointed at another binary, and, for development, at another state
directory, which it passes to robosled as `ROBOSLED_STATE_DIR`. Launch at login is a setting, off
by default, offered once the app runs from `/Applications`.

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

- What Homebrew installed (the robosled in use under brew's prefix, the app in an Applications
  folder) is upgraded with `brew upgrade --formula robosled/tap/robosled` and
  `brew upgrade --cask robosled/tap/robosled-menubar`. The app keeps running while brew replaces
  it, and restarts once the installed version changed. When the tap does not have the release yet,
  the app says so, changes nothing, and offers `brew update`: Homebrew reads its taps about once a
  day. The app waits for brew however long it takes. brew writes to
  `~/Library/Caches/io.github.robosled.menubar/brew-upgrade.log`, not to the app, so quitting the
  app does not stop it; the app then does not say how it ended.
- For anything else the button runs nothing. For robosled it shows the command to run, with a Copy
  button: `install.sh` for a robosled in `~/.local/bin`, the tap's `brew install` otherwise. For the
  app installed from the release's zip it links to the latest release, whose zip has the new app.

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

## License

MIT, see [LICENSE](LICENSE).
