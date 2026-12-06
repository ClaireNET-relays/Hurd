#!/bin/sh
# fsck.sh IMG [y] - e2fsck the root partition (read-only unless "y")
export PATH="$PATH:/sbin:/usr/sbin"
IMG=$1
START=$(sfdisk -d "$IMG" | awk -F'[=,]' '/type=83/ {gsub(/ /,"",$2); print $2; exit}')
echo "start=$START"
if [ "${2:-}" = y ]; then e2fsck -fy "$IMG?offset=$((START * 512))"; else e2fsck -fn "$IMG?offset=$((START * 512))"; fi
echo "e2fsck exit $?"

