#!/bin/sh
# Boot Debian GNU/Hurd amd64 under KVM, headless.
#   DISK=ide|ahci|virtio|virtio-scsi|virtio-blk  (default ide)   NET=e1000|virtio (default e1000)
#     virtio      = QEMU's default virtio-blk (transitional, legacy interface available)
#     virtio-scsi = modern-only virtio-scsi (1af4:1048), as on the target VPS
#     virtio-blk  = modern-only virtio-blk (1af4:1042)
#     On MACHINE=q35 these sit behind a PCIe root port, as on the VPS (q35 matches
#     its layout); ROOTPORT=0 puts them directly on bus 0 instead.
#   MACHINE=pc|q35 (default pc)   SMP=n (default 1)   CDROM=1 adds an empty DVD drive
#   EXTRA_FWD=hostfwd=tcp:127.0.0.1:8080-:8080 adds port forwards
#   SNAPSHOT=1 discards all disk writes on exit (safe for driver experiments)
# SSH: ./hssh   ORPort test: localhost:9001 -> guest 9001
# Monitor (HMP): nc -U hurd-monitor.sock   (screendump /path.png -f png, sendkey ...)
cd "$(dirname "$0")"
IMG=${IMG:-images/debian-hurd-amd64-20260314.img}
VBUS= RP=
if [ "${MACHINE:-pc}" = q35 ] && [ "${ROOTPORT:-1}" = 1 ]; then
  RP="-device pcie-root-port,id=rp1,chassis=1"; VBUS=",bus=rp1"
fi
case "${DISK:-ide}" in
  ide)    DISKARGS="-drive file=$IMG,format=raw,cache=writeback" ;;
  ahci)   DISKARGS="-drive file=$IMG,format=raw,cache=writeback,if=none,id=d0 -device ahci,id=ahci0 -device ide-hd,drive=d0,bus=ahci0.0" ;;
  virtio) DISKARGS="-drive file=$IMG,format=raw,cache=writeback,if=virtio" ;;
  virtio-scsi) DISKARGS="-drive file=$IMG,format=raw,cache=writeback,if=none,id=d0 $RP -device virtio-scsi-pci,id=scsi0$VBUS,disable-legacy=on,disable-modern=off -device scsi-hd,drive=d0,bus=scsi0.0" ;;
  virtio-blk)  DISKARGS="-drive file=$IMG,format=raw,cache=writeback,if=none,id=d0 $RP -device virtio-blk-pci,drive=d0$VBUS,disable-legacy=on,disable-modern=off" ;;
  *) echo "unknown DISK=$DISK" >&2; exit 1 ;;
esac
case "${NET:-e1000}" in
  e1000)  NIC=e1000 ;;
  virtio) NIC=virtio-net-pci ;;
  *) echo "unknown NET=$NET" >&2; exit 1 ;;
esac
[ "${SNAPSHOT:-0}" = 1 ] && SNAP=-snapshot
[ "${CDROM:-0}" = 1 ] && CD="-drive if=ide,media=cdrom"
exec qemu-system-x86_64 -enable-kvm -M "${MACHINE:-pc}" -cpu host -smp "${SMP:-1}" -m "${MEM:-1G}" \
  $DISKARGS $CD $SNAP \
  -netdev user,id=n0,hostfwd=tcp:127.0.0.1:2222-:22,hostfwd=tcp:127.0.0.1:9001-:9001${EXTRA_FWD:+,$EXTRA_FWD} \
  -device $NIC,netdev=n0 \
  -display none -vga std \
  -serial file:hurd-serial.log \
  -monitor unix:hurd-monitor.sock,server,nowait \
  -pidfile hurd.pid
