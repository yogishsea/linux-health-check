# Documentation

## Adding a new check

1. Write a `check_<name>()` function in `bin/health-check.sh` that reads its data, decides
   `OK` / `WARNING` / `CRITICAL`, and calls `add <check> <target> <status> <value> <message>`.
2. If it reads system data, read it from a variable that can be overridden with an `HC_*` environment
   variable, so it can be tested with fixture files.
3. Add it to the `--skip` list in `validate()`, the `usage()` text and `main()`.
4. Add fixtures and tests in `tests/` for OK, WARNING and CRITICAL.
5. Run `bash tests/run-tests.sh` and `shellcheck $(git ls-files '*.sh')`.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `services: systemd not running, skipped` | Containers or non-systemd hosts; expected. |
| Reboot check always OK on RHEL | Install `dnf-utils` (provides `needs-restarting`). |
| A mount point you don't care about warns | Add it with `--exclude-fs` or `EXCLUDE_FS` in the config. |
| Exit code 3 | Usage or config error; the message on stderr says which option or line. |
