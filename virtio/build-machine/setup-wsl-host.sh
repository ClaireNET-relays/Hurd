#!/bin/sh
# setup-wsl-host.sh - install the host tools for the Hurd build inside WSL2
# (Debian or Ubuntu). Run as your normal user:  sh setup-wsl-host.sh
set -eu
sudo apt-get update -q
sudo apt-get install -y -q qemu-system-x86 qemu-utils e2fsprogs util-linux fdisk \
	xz-utils openssh-client curl ca-certificates netcat-openbsd git
if [ ! -e /dev/kvm ]; then
	echo "NO /dev/kvm: enable nestedVirtualization in .wslconfig (see wslconfig.example),"
	echo "run 'wsl --shutdown' from PowerShell and try again."; exit 1
fi
if ! [ -r /dev/kvm ] || ! [ -w /dev/kvm ]; then
	sudo usermod -aG kvm "$USER"
	sudo chgrp kvm /dev/kvm; sudo chmod 660 /dev/kvm
	echo "Added $USER to the kvm group. Close this shell and open a new one (or 'wsl --shutdown')."
fi
ls -l /dev/kvm
free -h | head -2
df -h "$HOME" | tail -1
echo "Host tools ready. Next: the relay image (tor/hurd-relay-image/build-image.sh),"
echo "or the virtio package build VM (sh build-vm.sh create)."
