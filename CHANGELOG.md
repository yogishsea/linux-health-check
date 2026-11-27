# Changelog

All notable changes to this project are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.0.0] - 2026-11-27

### Added
- `bin/health-check.sh`: disk, inode, memory, swap, load-per-CPU, failed systemd units and
  pending-reboot checks; text and JSON output; Nagios-style exit codes.
- Config file support (`/etc/health-check.conf`), parsed against an allow-list and never sourced.
- Example config, systemd service and timer.
- Fixture-based test suite (`tests/run-tests.sh`) and GitHub Actions CI (ShellCheck, tests, smoke test,
  sensitive-data scan).
