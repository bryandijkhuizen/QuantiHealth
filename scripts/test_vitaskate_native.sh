#!/usr/bin/env bash
set -euo pipefail

# Vitaskate's lap detection, session analysis and workout plan live in the VitaskateKit
# Swift package and are tested on the Mac itself, without a simulator.
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT/VitaskateNative/VitaskateKit"
swift test
