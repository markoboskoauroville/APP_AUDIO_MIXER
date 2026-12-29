#!/bin/bash
# AAM-IN1: the installer's wait for silence counts meters, not `sounding`. Stand-in answers and clock: no app, no port, nothing installed, under a second.
#   run.sh      exit 0 = green
cd "$(dirname "$0")/../.." || exit 1
python3 tests/install/test_install.py
