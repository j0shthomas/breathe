#!/bin/bash
set -e
cd "$(dirname "$0")"

if [ ! -f breathe ] || [ breathe.swift -nt breathe ]; then
    echo "Compiling..."
    swiftc breathe.swift -o breathe
fi

# Launch by absolute path so the pattern below matches what we actually started.
# With a relative ./breathe the pkill never matched and restarts stacked instances.
BIN="$(pwd)/breathe"
pkill -xf "$BIN" 2>/dev/null || true

nohup "$BIN" > /dev/null 2>&1 &
echo "Breathe reminder started (PID $!)"
