#!/bin/bash
set -e
cd "$(dirname "$0")"

if [ ! -f breathe ] || [ breathe.swift -nt breathe ]; then
    echo "Compiling..."
    swiftc breathe.swift -o breathe
fi

# Kill any existing instance
pkill -f "$(pwd)/breathe" 2>/dev/null || true

nohup ./breathe > /dev/null 2>&1 &
echo "Breathe reminder started (PID $!)"
