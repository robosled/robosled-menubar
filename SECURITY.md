# Security policy

## Reporting a vulnerability

Report it privately, through GitHub: on this repository's **Security** tab, choose **Report a
vulnerability** (GitHub's private vulnerability reporting). Please do not open a public issue for
it. Include the app's version (Get Info on `Robosled.app`), robosled's (`robosled version`), the
macOS version, and the smallest sequence of steps that shows the problem.

Only the latest release is supported. A problem in robosled itself belongs to
[robosled's security policy](https://github.com/robosled/robosled/blob/main/SECURITY.md), whose
threat model this app shares: cooperative admission control for one user on one host, with every
process of that user trusted.

## Scope

The app runs no program but the `robosled` it found, `shuntman` at one fixed path,
`~/Library/Application Support/shuntman/bin/shuntman`, where there is one, for the machines listed
in Settings `/usr/bin/ssh`, and, when the person presses Update, Homebrew's `brew` from `/opt/homebrew/bin` or
`/usr/local/bin`. It never writes into robosled's state directory. It finds `robosled` in
`~/.local/bin` first, with no signature check: whoever can write there already decides what the
user's shell runs.

Its one network connection of its own is the update check: an unauthenticated HTTPS request to
api.github.com for the latest release of robosled/robosled and robosled/robosled-menubar, once a
day while "Check for updates daily" is on (the default), an hour after a failed check, and on Check
now. It sends GitHub the Mac's address and a fixed User-Agent, and nothing else. Update itself
downloads through `brew`.

## The update control

The adversary controls GitHub's answer or the path to it. The answer decides only what is shown:
its tag is read as three numbers and compared with the versions installed, and nothing from it
reaches a command line or a path. Every `brew` command is built from fixed names
(`brew upgrade --formula robosled/tap/robosled`, `brew upgrade --cask
robosled/tap/robosled-menubar`), and runs only when the person presses Update. Stop, once confirmed,
sends `SIGINT` to the `brew` the app started and its children. What gets installed
is the tap's formula or cask, whose sha256 Homebrew checks; the API cannot move that anchor.

Its actions are robosled's own commands, run with their arguments as an array, and, here, stopping
a running command with a `SIGTERM` after a confirmation. On another machine each is one `ssh` call
whose remote string is built only from fixed words, ids that match robosled's id grammar, and
sizes and a percent the app formats; no label or other text from a status document reaches it. The
host is the person's setting and goes after `--`, so `ssh` never reads it as an option.

## The machine order

While the popover is open the app runs `shuntman status --json`, and once per drop `shuntman order
NAME…`, each with its arguments as an array and no shell. A name comes from shuntman's status or from
a machine's `robosled status --json`, and only one that matches `^[A-Z0-9]{1,12}$` is kept, so none
can be read as an option. There is no signature check: whoever can write to that path already runs
shuntman's service as the user. The order stops no adversary. It decides which machine takes a CI
job first; shuntman stores it and copies it to the repositories it serves.

## The stop control

The adversary is a process that can write the state directory but may not signal other
processes, and forges a live hold. Before a `SIGTERM` the app reads `status` again and checks that:

- the hold is live and robosled marks it stoppable;
- its pid names one process: from 2 up, never 0, -1 or a process group;
- the process at that pid runs the very `robosled` file the app uses, by the device and inode of
  its mapped executable as the kernel reports them;
- the process started no later than its hold's admission plus 2 s. This guards against a pid
  reused under an honest hold, not against a forger, who writes that time (`start_ns`) itself;
- the person has seen the process's own command line, as the kernel reports it, and confirmed.

The checks run again after the confirmation, and nothing is sent unless they read the process that
was shown. Right before the signal the app reads that process's kernel facts once more (its
executable, start time and command line) and sends nothing if they changed; `status` is not read
again then.

What it does not defend: a writer of the state directory can still aim a stop at any process
running the same `robosled` file, such as another `robosled run`, one robosled itself would not stop
included, or a `robosled status`. The confirmation then shows that process's real command
line, and the person decides.
