#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/lint.sh
exec ./scripts/run-unit-tests.sh "$@"
