#!/bin/sh
# setroot2.sh IMG FROM TO - offline: grub.cfg root=part:2:device:FROM -> TO,
# fstab /dev/FROMs2 and /dev/FROMs1 -> TO. Keeps mode/owner. (wd0/sd0/ld0)
set -eu
export PATH="$PATH:/sbin:/usr/sbin"
IMG=$1; FROM=$2; TO=$3
START=$(sfdisk -d "$IMG" | awk -F'[=,]' '/type=83/ {gsub(/ /,"",$2); print $2; exit}')
FS="$IMG?offset=$((START * 512))"
T=$(mktemp -d)
for f in /boot/grub/grub.cfg /etc/fstab; do
    b=$(basename $f)
    debugfs -R "dump $f $T/$b" "$FS" 2>/dev/null
    [ -s "$T/$b" ] || { echo "could not read $f"; exit 1; }
    MODE=$(debugfs -R "stat $f" "$FS" 2>/dev/null | sed -n 's/.*Mode: *\([0-7]*\).*/\1/p' | head -1)
    if [ $b = grub.cfg ]; then
        sed -i "s|root=part:2:device:$FROM|root=part:2:device:$TO|" "$T/$b"
    else
        sed -i -e "s|^/dev/${FROM}s2\([[:space:]]\)|/dev/${TO}s2\1|" -e "s|^/dev/${FROM}s1\([[:space:]]\)|/dev/${TO}s1\1|" "$T/$b"
    fi
    debugfs -w "$FS" >/dev/null 2>&1 <<EOF
rm $f
write $T/$b $f
sif $f mode 010$MODE
sif $f uid 0
sif $f gid 0
EOF
done
rm -rf "$T"
debugfs -R "cat /boot/grub/grub.cfg" "$FS" 2>/dev/null | grep "^[[:space:]]*multiboot" | head -1
debugfs -R "cat /etc/fstab" "$FS" 2>/dev/null | grep "^/dev/"
