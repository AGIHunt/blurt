#!/bin/sh
# Checks that site/index.html and site/en/index.html are exactly what tools/site/build.py writes.
#   site/check.sh              # exit 0: the pages match; 1: they differ
set -eu
exec python3 "$(cd "$(dirname "$0")/.." && pwd)/tools/site/build.py" --check
