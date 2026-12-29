#!/bin/bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
exec python3 -B "$here/layers.py" "$@"
