#!/bin/bash
# AAM-T1 (v66): no tests/*/run.sh leaves a strip in the INSTALLED mixer. run.sh [test name ...]
exec python3 "$(dirname "$0")/test_clean.py" "$@"
