#!/bin/bash
# the logic tests alone: the part of tests/mono/run.sh that registers the test units too      exit 0 = green
exec "$(dirname "$0")/../mono/run.sh" logic
