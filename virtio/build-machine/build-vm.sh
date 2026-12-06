#!/bin/sh
# build-vm.sh - a persistent Debian GNU/Hurd (hurd-amd64) build VM for the
# virtio-scsi work, with build-deps for the rumpkernel and hurd packages.
#
#   sh build-vm.sh create    unpack the pinned base image, grow it, add an SSH
#                            key, boot it and install build-deps (run once)
#   sh build-vm.sh start     boot the VM (SATA disk, as the base image expects)
#   sh build-vm.sh ssh [cmd] log in, or run a command, as root
#   sh build-vm.sh stop      halt the VM
#   sh build-vm.sh destroy   stop it and delete the disk image (multi-GB)
#
# Run inside WSL2 (or native Linux) with /dev/kvm. Keep WORK on the Linux
# filesystem, not /mnt/c: it is much faster and keeps the image sparse.
# Settings: WORK (default ~/hurd-virtio), SIZE (15G), MEM (2G), SSH_PORT (2230).
set -eu
WORK=${WORK:-$HOME/hurd-virtio}
SIZE=${SIZE:-15G}
MEM=${MEM:-2G}
SSH_PORT=${SSH_PORT:-2230}
PINNED_NAME=debian-hurd-amd64-20260314.img.tar.xz
PINNED_SHA512=0c6151e7a402c065ef337841a2586e5c6a9799955d4f25d454cb7c6e6d54e7e2d52768aea0874a794aa285089a085c3b99702de475bc2fc4f250a2ce5a9f6cf0
RUMP_GIT=${RUMP_GIT:-https://salsa.debian.org/hurd-team/rumpkernel.git}
RUMP_TAG=${RUMP_TAG:-debian/0_20250111-10}
IMAGES=$WORK/images
IMG=$WORK/buildvm.img
KEY=$WORK/buildvm_key
PID=$WORK/buildvm.pid
export PATH="$PATH:/sbin:/usr/sbin"
mkdir -p "$WORK" "$IMAGES"
msg() { echo "build-vm: $*"; }
die() { msg "ERROR: $*"; exit 1; }
SSH="ssh -p $SSH_PORT -i $KEY -o UserKnownHostsFile=$WORK/known_hosts \
    -o StrictHostKeyChecking=no -o ConnectTimeout=10 -o ServerAliveInterval=60 root@127.0.0.1"

running() { [ -f "$PID" ] && kill -0 "$(cat "$PID")" 2>/dev/null; }

start() {
    [ -e /dev/kvm ] || die "no /dev/kvm (see setup-wsl-host.sh)"
    running && { msg "already running"; return; }
    qemu-system-x86_64 -enable-kvm -M q35 -cpu host -smp 1 -m "$MEM" \
        -drive file="$IMG",format=raw,cache=writeback \
        -netdev user,id=n0,hostfwd=tcp:127.0.0.1:$SSH_PORT-:22 -device e1000,netdev=n0 \
        -display none -vga std -serial file:"$WORK/serial.log" \
        -pidfile "$PID" -daemonize
    msg "booting, waiting for SSH on port $SSH_PORT (40-120 s)"
    sleep 40
    i=0; until $SSH -o BatchMode=yes true 2>/dev/null; do
        i=$((i + 1)); [ $i -lt 30 ] || die "VM did not come up on SSH (see $WORK/serial.log)"; sleep 10
    done
    msg "up"
}

stop() {
    running || { msg "not running"; return; }
    $SSH -o BatchMode=yes 'setsid sh -c "sleep 2; halt" </dev/null >/dev/null 2>&1 &' || true
    i=0; while running && [ $i -lt 30 ]; do sleep 2; i=$((i + 1)); done
    running && kill "$(cat "$PID")" || true
    rm -f "$PID"; msg "stopped"
}

create() {
    [ ! -e "$IMG" ] || die "$IMG exists; run 'destroy' first"
    TARBALL=$IMAGES/$PINNED_NAME
    if [ ! -f "$TARBALL" ]; then
        msg "downloading $PINNED_NAME"
        curl -fSL -o "$TARBALL.part" "https://cdimage.debian.org/cdimage/ports/latest/hurd-amd64/$PINNED_NAME" \
            || die "download failed (it may have rotated out of latest/; copy it from ClaireNET-Hurd images/ into $IMAGES)"
        mv "$TARBALL.part" "$TARBALL"
    fi
    echo "$PINNED_SHA512  $TARBALL" | sha512sum -c --quiet || die "base image does not match the pinned SHA-512"
    msg "unpacking"
    tar -xJOf "$TARBALL" | dd of="$IMG" bs=1M conv=sparse status=none

    msg "growing disk to $SIZE"
    truncate -s "$SIZE" "$IMG"
    PART=$(sfdisk -d "$IMG" | grep -n 'type=83' | head -1)
    [ -n "$PART" ] || die "no Linux (type 83) partition found"
    NUM=$(sfdisk -d "$IMG" | grep '^/' | grep -n 'type=83' | head -1 | cut -d: -f1)
    LAST=$(sfdisk -d "$IMG" | grep -c '^/')
    [ "$NUM" = "$LAST" ] || die "root partition $NUM is not the last one; grow it by hand"
    echo ', +' | sfdisk -q --no-reread -N "$NUM" "$IMG"
    START=$(sfdisk -d "$IMG" | awk -F'[=,]' '/type=83/ {gsub(/ /,"",$2); print $2; exit}')
    SECTS=$(sfdisk -d "$IMG" | awk -F'[=,]' '/type=83/ {gsub(/ /,"",$4); print $4; exit}')
    LOOP=$(sudo losetup --find --show --offset $((START * 512)) --sizelimit $((SECTS * 512)) "$IMG")
    sudo e2fsck -f -y "$LOOP" >/dev/null || [ $? -le 1 ] || { sudo losetup -d "$LOOP"; die "e2fsck failed"; }
    sudo resize2fs "$LOOP" || { sudo losetup -d "$LOOP"; die "resize2fs failed"; }
    sudo losetup -d "$LOOP"

    msg "adding SSH key"
    rm -f "$KEY" "$KEY.pub" "$WORK/known_hosts"
    ssh-keygen -q -t ed25519 -N '' -C hurd-virtio-buildvm -f "$KEY"
    debugfs -w "$IMG?offset=$((START * 512))" >/dev/null 2>&1 <<DBG
mkdir /root/.ssh
write $KEY.pub /root/.ssh/authorized_keys
sif /root/.ssh mode 040700
sif /root/.ssh uid 0
sif /root/.ssh gid 0
sif /root/.ssh/authorized_keys mode 0100600
sif /root/.ssh/authorized_keys uid 0
sif /root/.ssh/authorized_keys gid 0
DBG

    start
    msg "installing build-deps and source for hurd (slow on Hurd)"
    $SSH -o BatchMode=yes 'sh -s' <<'VM' || die "provisioning failed (see output above)"
set -eu
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
printf 'Dpkg::Options { "--force-confdef"; "--force-confold"; };\n' > /etc/apt/apt.conf.d/90noprompt
echo "deb-src http://deb.debian.org/debian sid main" > /etc/apt/sources.list.d/sid-src.list
apt-get update -q
apt-get install -y -q --no-install-recommends dpkg-dev devscripts quilt fakeroot git
apt-get build-dep -y -q hurd
mkdir -p /root/build && cd /root/build
apt-get source -q hurd
VM

    # rumpkernel's source is not in sid main (its binaries come from
    # debian-ports unreleased, which has no Sources), so use the packaging
    # git on salsa. Large clones over the VM's slirp network drop out, so
    # clone on the host and send it in as a git bundle over SSH.
    msg "cloning rumpkernel packaging from salsa (on the host)"
    rm -rf "$WORK/rumpkernel-src" "$WORK/rumpkernel.bundle"
    git clone -q "$RUMP_GIT" "$WORK/rumpkernel-src" || die "rumpkernel clone failed"
    git -C "$WORK/rumpkernel-src" bundle create "$WORK/rumpkernel.bundle" --all
    $SSH -o BatchMode=yes 'cat > /root/build/rumpkernel.bundle' < "$WORK/rumpkernel.bundle" \
        || die "copying rumpkernel bundle into the VM failed"
    msg "installing build-deps for rumpkernel (slow on Hurd)"
    $SSH -o BatchMode=yes "RUMP_GIT=$RUMP_GIT RUMP_TAG=$RUMP_TAG sh -s" <<'VM' || die "rumpkernel provisioning failed"
set -eu
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
cd /root/build
git clone -q rumpkernel.bundle rumpkernel
rm rumpkernel.bundle
cd rumpkernel
git remote set-url origin "$RUMP_GIT"
git checkout -q -b virtio-scsi "$RUMP_TAG"
apt-get build-dep -y -q ./
cd /root/build
ls -d */
df -h / | tail -1
VM
    rm -f "$WORK/rumpkernel.bundle"
    msg "ready. Sources are in /root/build in the VM. Log in with: sh build-vm.sh ssh"
}

case ${1:-} in
    create) create ;;
    start) start ;;
    stop) stop ;;
    ssh) shift; exec $SSH "$@" ;;
    destroy) stop; rm -f "$IMG"; msg "deleted $IMG" ;;
    *) sed -n '2,16p' "$0"; exit 2 ;;
esac

