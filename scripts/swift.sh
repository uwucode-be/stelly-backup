#!/bin/sh
# Build outside ~/Documents: iCloud Drive syncing build products stalls the compiler.
exec swift "${1:-test}" --scratch-path "$HOME/Library/Caches/stelly-build"
