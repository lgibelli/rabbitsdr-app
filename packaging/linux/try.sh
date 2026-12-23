#!/bin/bash
# Whether an installed RabbitSDR starts, shows its page and stops cleanly, with the demo, for a person who isn't root.
set -euo pipefail
id tryer > /dev/null 2>&1 || useradd -m tryer
as() { runuser -u tryer -- env HOME=/home/tryer "$@"; }
as rabbitsdr --version
as rabbitsdr --demo --no-browser --port 8099 > /tmp/try.log 2>&1 &
for _ in $(seq 30); do curl -sf -o /tmp/page http://127.0.0.1:8099/ && break; sleep 1; done
grep -qi '<title>[^<]*RabbitSDR' /tmp/page || { cat /tmp/try.log; echo "no page" >&2; exit 1; }
pid=""; for p in /proc/[0-9]*; do [ "$(readlink "$p/exe" 2> /dev/null)" = /usr/lib/rabbitsdr/rabbitsdr ] && pid=${p#/proc/}; done; [ -n "$pid" ]
sleep 20         # the first look around
before=$(awk '{print $14 + $15}' "/proc/$pid/stat"); sleep 5; after=$(awk '{print $14 + $15}' "/proc/$pid/stat")
echo "it uses $(( (after - before) * 100 / $(getconf CLK_TCK) / 5 )) % of one processor core and $(awk '/VmRSS/ {print int($2 / 1024)}' "/proc/$pid/status") MB"
kill -TERM "$pid"
for _ in $(seq 20); do kill -0 "$pid" 2> /dev/null || break; sleep 1; done
if kill -0 "$pid" 2> /dev/null; then echo "it doesn't stop" >&2; exit 1; fi
cat /tmp/try.log
[ ! -e /root/.local/share/rabbitsdr ] && echo "started, shown and stopped"
