# linux-health-check

[![CI](https://github.com/yogishsea/linux-health-check/actions/workflows/shellcheck.yml/badge.svg)](https://github.com/yogishsea/linux-health-check/actions/workflows/shellcheck.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Fast, dependency-free health check for Linux servers (RHEL, Rocky, Ubuntu): one Bash script,
a readable report or JSON, and monitoring-friendly exit codes.

```text
$ health-check.sh
[OK      ] disk     / 32% used
[WARNING ] disk     /var 86% used
[OK      ] inode    / 4% inodes used
[OK      ] memory   memory 41% used (4712 MiB available)
[OK      ] swap     swap 0% used
[OK      ] load     load 0.62 on 4 CPU(s) = 0.16 per CPU
[WARNING ] services failed units: nginx.service
[OK      ] reboot   no reboot pending
SUMMARY: WARNING - 8 checks on web01
```

## Why

Most servers need the same handful of answers before anyone digs deeper: *Is a filesystem filling up?
Is memory or swap under pressure? Is the box overloaded? Did a service fail? Is a reboot pending after
patching?* This tool answers all of them in under a second, with no agents, packages or root access
required, and returns an exit code that cron, systemd timers, Nagios/Icinga or any script can act on.

## Features

- **Seven checks:** disk usage, inode usage, memory (based on `MemAvailable`), swap, 1-minute load
  **per CPU**, failed systemd units, pending reboot (`/var/run/reboot-required` or `needs-restarting -r`).
- **Exit codes:** `0` OK, `1` WARNING, `2` CRITICAL, `3` UNKNOWN (usage error), the Nagios plugin convention.
- **JSON output** (`--json`) for dashboards, log pipelines and other tools.
- **Sensible defaults, all configurable** on the command line or in `/etc/health-check.conf`.
- **Safe config handling:** the config file is *parsed* against an allow-list of keys, never `source`d,
  so a modified config file cannot run commands.
- **Ignores noise:** pseudo filesystems (tmpfs, overlay, squashfs) and `/snap`, `/run`, `/sys` are skipped.
- **Pure Bash + coreutils:** works on RHEL/Rocky 8-9 and Ubuntu 22.04+; no Python, no packages.

## Requirements

- Bash 4+, GNU coreutils (`df`, `awk`, `getconf`), `/proc`
- Optional: systemd (failed-unit check), `needs-restarting` from `dnf-utils`/`yum-utils` (RHEL reboot check)

## Installation

```bash
git clone https://github.com/yogishsea/linux-health-check.git
sudo install -m 0755 linux-health-check/bin/health-check.sh /usr/local/bin/health-check.sh
# optional settings:
sudo install -m 0644 linux-health-check/examples/health-check.conf /etc/health-check.conf
```

## Usage

```bash
health-check.sh                      # full report
health-check.sh --quiet              # only WARNING / CRITICAL lines + summary
health-check.sh --json               # machine-readable
health-check.sh -w 85 -c 95          # disk/inode/memory thresholds (%)
health-check.sh --skip reboot,swap   # skip checks
health-check.sh --load-warn 2 --load-crit 4
echo $?                              # 0 OK, 1 WARNING, 2 CRITICAL, 3 UNKNOWN
```

| Option | Default | Meaning |
|---|---|---|
| `-w, --warn PCT` | 80 | Warning threshold for disk, inode and memory use |
| `-c, --crit PCT` | 90 | Critical threshold for disk, inode and memory use |
| `--swap-warn / --swap-crit PCT` | 50 / 80 | Swap thresholds |
| `--load-warn / --load-crit N` | 1.5 / 3.0 | 1-minute load average **per CPU** |
| `--skip LIST` | none | `disk,inode,memory,swap,load,services,reboot` |
| `--exclude-fs REGEX` | `^/(snap\|run\|sys\|proc\|dev)(/\|$)` | Mount points to ignore |
| `-j, --json` | | JSON output |
| `-q, --quiet` | | Show only problems |
| `--config FILE` | `/etc/health-check.conf` | Settings file (`KEY=VALUE`) |

### JSON example

```json
{"host":"web01","version":"1.0.0","status":"WARNING","checks":[
  {"check":"disk","target":"/var","status":"WARNING","value":"86","message":"/var 86% used"}
]}
```

## Running it on a schedule

**systemd timer (every 15 minutes, results in the journal):**

```bash
sudo cp examples/health-check.service examples/health-check.timer /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now health-check.timer
journalctl -u health-check.service
```

**cron, email only when something is wrong:**

```cron
*/15 * * * * /usr/local/bin/health-check.sh --quiet >/tmp/hc.out || mail -s "health: $(hostname)" ops@example.com </tmp/hc.out
```

**Nagios / Icinga / NRPE:** use it directly as a check command; the exit codes follow the plugin convention.

## How it works

Each check reads standard sources (`df -P`, `/proc/meminfo`, `/proc/loadavg`, `systemctl`) and
compares the value with its thresholds. Every result is recorded with a status, and the script exits
with the worst status seen. Memory uses `MemAvailable` rather than "free" memory, because Linux uses
spare RAM for cache, so "free" is misleading. Load is divided by the CPU count, because a load of 4 is
idle on a 16-core server but overloaded on a 2-core one.

## Development

```bash
bash tests/run-tests.sh                 # 23 fixture-based tests, no root needed
shellcheck $(git ls-files '*.sh')       # lint
bash tools/scan-sensitive.sh            # check for secrets / internal details before pushing
```

The test suite feeds the script fixture files through `HC_*` environment variables (for example
`HC_MEMINFO`, `HC_DF`), so every check can be tested for OK, WARNING and CRITICAL without touching the
real system. GitHub Actions runs ShellCheck, the tests, a smoke test and the sensitive-data scan on
every push.

## Security

See [SECURITY.md](SECURITY.md). The script needs no root privileges and makes no network calls.

## Licence

MIT. See [LICENSE](LICENSE).

## Author

Yogish Baraskar · https://www.sol2lin.com
