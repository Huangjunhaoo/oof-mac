#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
exec bash build.sh "${1:-../OOF-0.5.36.zip}" --test
