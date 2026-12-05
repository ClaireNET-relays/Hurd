#!/bin/sh
# run-abcd.sh IMAGE — tests A-D, one boot each, serial log kept:
#   A virtio-scsi on PCI bus 0 (sd0)      B virtio-scsi behind a root port (sd0)
#   C AHCI behind a root port (wd0)       D virtio-blk behind a root port (ld0)
# Logs: work/tests/test-X.log and serial-X.log (L=DIR to change).
# Each line reports test-image.sh's ok/FAIL counts and the rump boot
# warnings ("error(s) while detecting hardware", "no matching child").
. "$(dirname "$0")/common.sh"
IMG=${1:?usage: run-abcd.sh IMAGE}; L=${L:-work/tests}; mkdir -p "$L"
run() {	# name, env...
	n=$1; shift; vm_quit
	echo "=== test $n: $* ($(date -u +%T))"
	env SERIAL=1 "$@" ./test-image.sh "$IMG" > "$L/test-$n.log" 2>&1; echo "exit $?" >> "$L/test-$n.log"
	cp "$(ls -t work/serial-*.log | head -1)" "$L/serial-$n.log"
	echo "    ok=$(grep -c '^  ok ' "$L/test-$n.log") fail=$(grep -c 'FAIL' "$L/test-$n.log") hwwarn=$(grep -c 'error.* while detecting hardware' "$L/serial-$n.log") nochild=$(grep -c 'no matching child' "$L/serial-$n.log") disk=$(grep -m1 -oE '(sd0|ld0|wd0) at [a-z]+[0-9]' "$L/serial-$n.log")"
}
run A TEST_DISK=virtio-scsi ROOTPORT=0
run B TEST_DISK=virtio-scsi ROOTPORT=1
run C TEST_DISK=sata ROOTPORT=1
run D TEST_DISK=virtio-blk
vm_quit
echo "=== done $(date -u +%T)"
