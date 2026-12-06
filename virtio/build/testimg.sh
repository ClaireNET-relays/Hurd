#!/bin/sh
# testimg.sh - edit a test image by booting it (no snapshot) on SATA, as
# build-vm.sh does, on its own SSH port, so the build VM can stay separate.
#   sh testimg.sh boot IMG     boot IMG writable on SATA, wait for SSH
#   sh testimg.sh ssh [cmd]    run as root in it
#   sh testimg.sh halt         halt it and wait for QEMU to exit
set -eu
WORK=${WORK:-$HOME/hurd-virtio}
PORT=${TPORT:-2231}
KEY=${TKEY:-$WORK/buildvm_key}
TUSER=${TUSER:-root}
SUDO=; [ "$TUSER" = root ] || SUDO="sudo "
PID=$WORK/testimg.pid
SSH="ssh -p $PORT -i $KEY -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
    -o StrictHostKeyChecking=no -o ConnectTimeout=10 -o ServerAliveInterval=60 -o BatchMode=yes $TUSER@127.0.0.1"
running() { [ -f "$PID" ] && kill -0 "$(cat "$PID")" 2>/dev/null; }
case ${1:-} in
boot)
    IMG=$2
    running && { echo "testimg: already running"; exit 1; }
    rm -f "$WORK/known_hosts_test"
    qemu-system-x86_64 -enable-kvm -M q35 -cpu host -smp 1 -m 2G \
        -drive file="$IMG",format=raw,cache=writeback \
        -netdev user,id=n0,hostfwd=tcp:127.0.0.1:$PORT-:22 -device e1000,netdev=n0 \
        -display none -vga std -serial file:"$WORK/testimg-serial.log" \
        -pidfile "$PID" -daemonize
    sleep 40
    i=0; until $SSH true 2>/dev/null; do
        i=$((i + 1)); [ $i -lt 30 ] || { echo "testimg: no SSH"; exit 1; }; sleep 10
    done
    echo "testimg: up" ;;
ssh) shift; exec $SSH "$@" ;;
halt)
    $SSH "${SUDO}setsid sh -c 'sleep 2; halt' </dev/null >/dev/null 2>&1 &" || true
    i=0; while running && [ $i -lt 60 ]; do sleep 2; i=$((i + 1)); done
    running && { echo "testimg: forcing quit"; kill "$(cat "$PID")"; sleep 2; }
    rm -f "$PID"; echo "testimg: halted" ;;
*) echo "usage: testimg.sh boot IMG | ssh [cmd] | halt"; exit 2 ;;
esac

