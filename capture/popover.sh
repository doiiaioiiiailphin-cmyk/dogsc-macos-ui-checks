#!/usr/bin/env bash
set -euo pipefail
[[ $# == 2 ]] || { echo 'Usage: bash capture/popover.sh CLEAN_DOGSC_ROOT EMPTY_OUTPUT_FOLDER' >&2; exit 2; }
exec python3 -B "$(cd "$(dirname "$0")" && pwd -P)/popover.py" "$1" "$2"

