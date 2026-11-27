# Contributing

Thanks for your interest!

1. Open an issue describing the bug or idea before large changes.
2. Fork the repository and create a branch: `git checkout -b fix/short-description`.
3. Keep scripts ShellCheck-clean: `shellcheck $(git ls-files '*.sh')`.
4. Run `bash tools/scan-sensitive.sh` - never commit real hostnames, IPs, credentials or company details.
5. Open a pull request with a clear description of what changed and why.
