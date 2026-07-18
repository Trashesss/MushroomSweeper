#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c debug --product MushroomSweeperApp
BINARY=".build/debug/MushroomSweeperApp"
codesign --force --sign - --identifier dev.mushroomsweeper.debug "$BINARY"
exec "$BINARY"
