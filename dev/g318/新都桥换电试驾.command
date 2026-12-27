#!/bin/zsh
set -eu
cd -- "$(dirname -- "$0")"
exec /usr/bin/env python3 drive_swap.py xinduqiao --demo "$@"
