# Shared helpers for the tests/ scripts. Source it; sets HERE (hurd-relay-image/).
HERE=$(cd "$(dirname "$0")/.." && pwd)
cd "$HERE" || exit 1
# test-image.sh's VM: tester@127.0.0.1:2224 with work/test_key
TSSH="ssh -p ${SSH_PORT:-2224} -i work/test_key -o UserKnownHostsFile=work/test_known_hosts -o StrictHostKeyChecking=no -o BatchMode=yes -o ConnectTimeout=10 tester@127.0.0.1"
wait_up() { i=0; until $TSSH true 2>/dev/null; do i=$((i+1)); [ $i -lt 60 ] || return 1; sleep 10; done; }
# Stop the test VM cleanly. A monitor "quit" alone is a power cut, and the
# image's ext2 root has no journal: the next boot can stop at a manual fsck.
vm_halt() { $TSSH 'sudo halt' >/dev/null 2>&1 && sleep 40; echo quit | nc -q1 -U work/test-monitor.sock >/dev/null 2>&1; sleep 3; }
vm_quit() { echo quit | nc -q1 -U work/test-monitor.sock >/dev/null 2>&1; sleep 3; }
