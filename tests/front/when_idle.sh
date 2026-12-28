#!/bin/bash
# when_idle.sh <seconds idle> <max wait s> <command...>: runs it under the lease chrome-front once nobody has touched the Mac for that long
need=$1; max=$2; shift 2; t=$(date +%s)
while :; do
  i=$(ioreg -c IOHIDSystem | awk '/HIDIdleTime/{print int($NF/1e9); exit}')
  [ "$i" -ge "$need" ] && break
  [ $(( $(date +%s)-t )) -gt "$max" ] && { echo "never idle for $need s in $max s: NOT RUN"; exit 3; }
  sleep 5
done
exec dispatch with chrome-front --who "aam-fr1" --what "mixer front test, about 40 s, built-in display" --ttl 180 -- "$@"
