#!/bin/sh
# Usage: DISK=.. NET=.. ./test-boot.sh <label>  — boots with SNAPSHOT=1, waits up to 150s
# for guest sshd, runs checks, screenshots console, then powers off.
cd "$(dirname "$0")"; L=$1; OUT=${OUTDIR:-.}
SNAPSHOT=1 ./run-hurd.sh & sleep 3
ok=0; for i in $(seq 1 50); do
  b=$(timeout 3 nc 127.0.0.1 2222 </dev/null 2>/dev/null | head -c 20)
  case "$b" in SSH-*) ok=1; break;; esac; sleep 2; done
echo "screendump $OUT/$L.png -f png" | nc -U -q1 hurd-monitor.sock >/dev/null
if [ $ok = 1 ]; then
  echo "[$L] BOOT+SSH OK"
  ./hssh 'echo root: $(showtrans /dev/wd0s2 2>/dev/null; ls /dev | grep -E "^(wd|sd|ld|vd)[0-9]$" | tr "\n" " "); df -h / | tail -1; showtrans /servers/socket/2; getent hosts deb.debian.org | head -1; timeout 20 apt-get -q update 2>&1 | tail -1; echo tor: $(pgrep -ax tor)'
  ./hssh halt >/dev/null 2>&1
else
  echo "[$L] NO SSH after ~150s (see $OUT/$L.png)"
  echo quit | nc -U -q1 hurd-monitor.sock >/dev/null
fi
for i in $(seq 1 30); do kill -0 $(cat hurd.pid) 2>/dev/null || break; sleep 2; done
kill -0 $(cat hurd.pid) 2>/dev/null && echo quit | nc -U -q1 hurd-monitor.sock >/dev/null
wait; echo "[$L] done"
