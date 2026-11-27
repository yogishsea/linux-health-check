#!/usr/bin/env bash
# scan-sensitive.sh - run before every push. Flags content that must not be published:
# private IP addresses, internal domains, credentials, private keys, cloud keys.
# Usage: bash tools/scan-sensitive.sh [path]      Exit status 1 if anything is found.
# Add allowed patterns (one extended regex per line) to .scan-allow in the repo root.
set -uo pipefail

target="${1:-.}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
allow="$here/../.scan-allow"
found=0

check() {  # $1 = label, $2 = extended regex
    local hits
    hits=$(grep -rInE --binary-files=without-match \
               --exclude-dir=.git --exclude="$(basename "$0")" --exclude=.scan-allow \
               "$2" "$target" 2>/dev/null \
           | grep -vE 'example\.(com|org|net)|<[A-Za-z_]+>' \
           | { if [[ -s "$allow" ]]; then grep -vEf <(grep -vE '^[[:space:]]*(#|$)' "$allow"); else cat; fi; } \
           || true)
    if [[ -n "$hits" ]]; then
        printf '=== %s ===\n%s\n\n' "$1" "$hits"
        found=1
    fi
}

check "Private IPv4 addresses"   '\b(10\.[0-9]{1,3}|192\.168|172\.(1[6-9]|2[0-9]|3[01]))\.[0-9]{1,3}\.[0-9]{1,3}\b'
check "Internal domains"         '\.(corp|local|internal|intra|lan)\b'
check "Passwords / secrets"      '(passw(or)?d|secret|token|api[_-]?key)[[:space:]]*[=:][[:space:]]*[^[:space:]$<{]'
check "Private keys"             'BEGIN (RSA |EC |OPENSSH |DSA )?PRIVATE KEY'
check "AWS access keys"          'AKIA[0-9A-Z]{16}'
check "GitHub tokens"            'gh[pousr]_[A-Za-z0-9]{36,}'

if (( found )); then
    echo "Review the matches above. Replace real values with placeholders (e.g. host01.example.com, <PASSWORD>)."
    exit 1
fi
echo "No sensitive patterns found."
