#!/bin/bash
set -euo pipefail
script_dir="$(cd "$(dirname "$0")" && pwd)"
if [ "$#" -ge 1 ]; then destination="$1"; else destination="$script_dir/stockfish-runtime"; fi
temporary_dir="$(mktemp -d)"
trap 'rm -rf "$temporary_dir"' EXIT

archive="$temporary_dir/stockfish-macos-universal.tar.gz"
url="https://github.com/official-stockfish/Stockfish/releases/download/sf_19/stockfish-macos-universal.tar.gz"
expected_sha256="a1f0e3bcc5a6927a11fe6fc8e54a779754645f3c2bae2cf13420fd1957adaa77"

if [ "$#" -ge 2 ]; then
    cp "$2" "$archive"
else
    curl --fail --location --silent --show-error --retry 3 "$url" --output "$archive"
fi
actual_sha256="$(/usr/bin/shasum -a 256 "$archive" | /usr/bin/awk '{print $1}')"
if [ "$actual_sha256" != "$expected_sha256" ]; then
    printf 'Stockfish archive checksum mismatch. Expected %s, received %s.\n' "$expected_sha256" "$actual_sha256" >&2
    exit 1
fi

mkdir -p "$temporary_dir/extracted" "$destination"
tar -xzf "$archive" -C "$temporary_dir/extracted" \
    stockfish/stockfish-macos-universal stockfish/Copying.txt stockfish/AUTHORS
install -m 755 "$temporary_dir/extracted/stockfish/stockfish-macos-universal" "$destination/stockfish"
install -m 644 "$temporary_dir/extracted/stockfish/Copying.txt" "$destination/Copying.txt"
install -m 644 "$temporary_dir/extracted/stockfish/AUTHORS" "$destination/AUTHORS"
install -m 644 "$script_dir/LICENSE-AND-SOURCE.md" "$destination/LICENSE-AND-SOURCE.md"
