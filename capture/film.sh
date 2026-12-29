#!/bin/bash
# Compile exact audited DogSC source ranges against the native Apple SDK.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
exec python3 -B "$here/film.py" "$@"
