# virtio10 build and test results

Date: 2026-12-01. Host: WSL2 Debian 12, QEMU/KVM. The build ran in the build VM (`~/hurd-virtio/build-vm.sh`, 1 vCPU).

virtio10 = virtio9 + the rumpdisk link-order fix + the pfinet route-cache fix (hurd-virtio issue #6). The rumpkernel is unchanged: the `0~20250111-11~virtio9` debs are copied from `release-virtio9` (byte-identical, same SHA-256).

## Summary

| Step | Result |
|---|---|
| hurd `1:0.9.git20261028-5~virtio10` build | PASS (19.5 min) |
| `pfinet-route-cache.diff` applied and compiled | PASS: `rt_hash_table` is 0x4000 bytes (2048 buckets) in all three builds and in the linked pfinet |
| postinst migrates `/dev/sd*`, creates `/dev/ld0*` | PASS (no manual MAKEDEV) |
| a. virtio-scsi behind root port, root `sd0s2`, swap `sd0s1` | PASS: login in 30 s, 0 detect errors |
| b. virtio-blk behind root port, root `ld0s2`, swap `ld0s1` | PASS: login in 31 s, 0 detect errors |
| c. AHCI on bus 0, root `wd0s2`, CD attached | PASS: login in 23 s, `cd0` via `atapibus0` |
| rtfill 6000 on stock virtio9 hurd | FAIL, as expected: ENOBUFS from socket 4054, loopback probe ENOBUFS |
| rtfill 6000 on virtio10 hurd | PASS: 6000 pending, 0 ENOBUFS, loopback OK |
| rtfill 20000 on virtio10 hurd | PASS: 20000 pending, 0 ENOBUFS, loopback OK |

## Sources

- hurd: salsa `hurd-team/hurd` master at `dee55e8f4`, then `git am input/hurd-debian-0001-virtio-linkorder.patch`. As with virtio9, `git am` printed only trailing-whitespace warnings from context lines in the embedded quilt patches.
- `input/pfinet-route-cache.diff` was added as `debian/patches/pfinet-route-cache.diff` and appended to `debian/patches/series`, after `git-makedev-sd-ld`. In the build VM, `quilt push -a` applied all patches cleanly, and `quilt pop -a` removed them again.
- Top changelog entry: `1:0.9.git20261028-5~virtio10`, dated 2026-12-01. It adds two items: the virtio drivers are linked before `rumpdev_pci_virtio`, and the pfinet route cache is enlarged.
- Build: `DEB_BUILD_OPTIONS="nocheck noddebs" dpkg-buildpackage -b -us -uc -d`, from the tree (no orig tarball). Log: `extra/hurd-build10.log`.
- rumpkernel `0~20250111-11~virtio9` was installed in the build VM and in the test images.

### Patch check in the build

`dpkg-source` applies the series at the start of the build (log line 57: `applying pfinet-route-cache.diff`) and unapplies it at the end (line 42192). A grep of the tree after the build therefore shows 256 again. The compiled objects show the patch was in effect:

```
build-deb/pfinet/route.o:  0000000000000000 0000000000004000 B rt_hash_table
build-udeb/pfinet/route.o: 0000000000000000 0000000000004000 B rt_hash_table
build-prof/pfinet/route.o: 0000000000000000 0000000000004000 B rt_hash_table
build-deb/pfinet/pfinet:   0000000000460e00 0000000000004000 B rt_hash_table
```

0x4000 bytes = 2048 pointers (it would be 0x800 for 256).

## postinst (test image = build VM image with stock hurd `-4` and rumpkernel ~virtio9, then `apt-get install` of hurd, hurd-libs0.3, hurd-dev ~virtio10)

```
--- before install
sd0    /hurd/storeio sd0
sd0s1  /hurd/storeio sd0s1
sd0s2  /hurd/storeio sd0s2
ld0    showtrans: /dev/ld0: No such file or directory
--- after install (postinst only, no manual MAKEDEV)
sd0    /hurd/storeio @/dev/disk:sd0
sd0s1  /hurd/storeio -T typed part:1:device:@/dev/disk:sd0
sd0s2  /hurd/storeio -T typed part:2:device:@/dev/disk:sd0
ld0    /hurd/storeio @/dev/disk:ld0
ld0s1  /hurd/storeio -T typed part:1:device:@/dev/disk:ld0
...
ld0s4  /hurd/storeio -T typed part:4:device:@/dev/disk:ld0
```
apt exited 0. Its only warnings were the unrelated `update-alternatives` ones for `w`. Full output: `extra/mk-test10.log`.

## Boot tests

All boots used ClaireNET-Hurd `run-hurd.sh` via `timed-boot.sh`, with MACHINE=q35, UP gnumach, SNAPSHOT=1, `console=com0` and 1 GiB RAM, as for virtio9. Times are measured from QEMU start. Run-to-run variation on this host is about 6 s.

| Boot | Login / SSH | `error while detecting hardware` | `errors while detecting hardware` | `no matching child driver` | virtio9 (same counts) |
|---|---|---|---|---|---|
| a. virtio-scsi | 30 s / 28 s | 0 | 0 | 0 | 28 s; 1 / 0 / 1 |
| b. virtio-blk | 31 s / 29 s | 0 | 0 | 0 | 26 s; 0 / 1 / 2 |
| c. AHCI + CD | 23 s / 21 s | 0 | 0 | 0 | 27 s; 0 / 0 / 0 |

The link-order fix removes the hardware-detection warnings: no `WARNING: N error(s) while detecting hardware` line appears in any boot.

### a. virtio-scsi behind a PCIe root port (`serial-virtio-scsi.log`): PASS

```
224:[   1.0000050] ppb0 at pci0 dev 2 function 0: vendor 1b36 product 000c (rev. 0x00)
272:[   1.0500050] virtio0 at pci1 dev 0 function 0
274:[   1.0500050] vioscsi0 at virtio0: features: 0x110000000<V1,INDIRECT_DESC>
302:[   1.8100050] scsibus0 at vioscsi0: 256 targets, 16384 luns per target
303:[   1.8400050] sd0 at scsibus0 target 0 lun 0: <QEMU, QEMU HARDDISK, 2.5+> disk fixed
304:[   1.8600050] sd0: 15360 MB, 16383 cyl, 16 head, 120 sec, 512 bytes/sect x 31457280 sectors
306:Hurd server bootstrap: ext2fs[part:2:device:sd0] exec startup/hurd/proc: ...
316:Activating swap...done.
317:Checking root file system.../dev/sd0s2: clean, ...
354:login:
```
`vioscsi0` now attaches on the line right after `virtio0` (line 274), with no `no matching child driver` line between them. Root is `/dev/sd0s2` (writable), and `/dev/sd0s1` is active as swap (975868 KiB). No `rumpdisk: waiting for` line. dd test: `104857600 bytes (105 MB, 100 MiB) copied, 0.607082 s, 173 MB/s`; dd + sync took 1 s.

### b. virtio-blk behind a PCIe root port (`serial-virtio-blk.log`): PASS

```
272:[   1.0500050] virtio0 at pci1 dev 0 function 0
274:[   1.0500050] ld0 at virtio0: features: 0x110000a54<V1,INDIRECT_DESC,CONFIG_WCE,FLUSH,BLK_SIZE,GEOMETRY,SEG_MAX>
299:[   1.7200050] ld0: 15360 MB, 16383 cyl, 16 head, 63 sec, 512 bytes/sect x 31457280 sectors
301:[   3.8400050] atapibus0 at atabus2: 1 targets
302:[   3.8800050] cd0 at atapibus0 drive 0: <QEMU DVD-ROM, QM00005, 2.5+> cdrom removable
305:Hurd server bootstrap: ext2fs[part:2:device:ld0] ...
328:Checking root file system.../dev/ld0s2: clean, ...
381:login:
```
Root is `/dev/ld0s2`, and `/dev/ld0s1` is active as swap.

### c. AHCI on bus 0 + CD (`serial-ahci.log`): PASS

```
222:[   1.0000050] ahcisata0 at pci0 dev 2 function 0: vendor 8086 product 2922 (rev. 0x02)
294:[   1.7900050] wd0 at atabus0 drive 0
297:[   1.8200050] wd0: 15360 MB, 31207 cyl, 16 head, 63 sec, 512 bytes/sect x 31457280 sectors
301:[   3.8200050] atapibus0 at atabus6: 1 targets
302:[   3.8200050] cd0 at atapibus0 drive 0: <QEMU DVD-ROM, QM00001, 2.5+> cdrom removable
305:Hurd server bootstrap: ext2fs[part:2:device:wd0] ...
381:login:
```
Root is `/dev/wd0s2`, and `/dev/wd0s1` is active as swap.

## pfinet route-cache load test (`rtfill-virtio9.log`, `rtfill-virtio10.log`)

Setup: the AHCI test image, booted with q35, UP gnumach, SNAPSHOT=1 and 1 GiB RAM. NIC is e1000 with `-netdev user,restrict=on` plus the SSH hostfwd (`extra/rtfill-boot.sh`). `rtfill.c` was compiled in the guest with `gcc -std=gnu99 -O2` and run as root over SSH. For (i), the image was `test9.img` (stock virtio9 hurd); for (ii), `test10.img` (virtio10 hurd).

One change to the brief's setup: with `restrict=on`, QEMU's DHCP server sends no router option. With no gateway, pfinet failed every connect at once with `Network is unreachable` instead of leaving it in SYN_SENT (seen in a first virtio9 run, which I discarded). The script now re-adds `--gateway=10.0.2.2` with `fsysopts /servers/socket/2` after boot, keeping the other options. SYNs then go to 10.0.2.2, and the restricted QEMU network drops them, so the sockets stay in SYN_SENT as intended. The fd rlimit was no problem: rtfill raises its own (`ulimit -Hn` is unlimited as root).

### (i) stock virtio9 hurd: FAIL (expected)

```
probe connect 127.0.0.1:22: OK
n=6000 pending=4093 enobufs=1907 (first at 4054) other=0
probe connect 127.0.0.1:22: No buffer space available
RESULT: FAIL
```
- The first ENOBUFS came at socket 4054, and 4093 connects got through in all (the cache limit is 256 × 16 = 4096 entries). While the sockets were held, the loopback connect also failed with ENOBUFS.
- pfinet RSS: 2.5M before, 10.8M after. SSH kept working, and a new loopback probe after rtfill exited was OK.

### (ii) virtio10 hurd: PASS

```
===== ./rtfill 6000 22
probe connect 127.0.0.1:22: OK
n=6000 pending=6000 enobufs=0 (first at -1) other=0
probe connect 127.0.0.1:22: OK
RESULT: PASS          (4 s)
===== ./rtfill 20000 22
probe connect 127.0.0.1:22: OK
n=20000 pending=20000 enobufs=0 (first at -1) other=0
probe connect 127.0.0.1:22: OK
RESULT: PASS          (16 s)
```
- pfinet RSS (VSize 693-694M throughout): 2.49M before, 16.4M after 6000, and 49M after 20000 (49.1M a few seconds later). RSS is not given back after the sockets close, but the RSS figure did not grow further while idle.
- pfinet stayed responsive. SSH worked straight after each run (0-1 s), and a separate loopback probe after each run was OK.
- The 20000 run came straight after the 6000 run in the same boot.

## Observations (not failures)

- In test a there is again no `cd0`/`atapibus` line, although QEMU's default q35 DVD drive should be present. This matches virtio8 and virtio9, so it is not a regression.
- Tests b and c log 14 lines of `cd0: dos partition I/O error`, from probes of the empty DVD drive, the same as in earlier builds. Test a has none.
- Boot times (30/31/23 s against virtio9's 28/26/27 s) are within this host's noise.

## Files

- 21 debs: the 5 hurd `~virtio10` debs and the 16 rumpkernel `~virtio9` debs. `SHA256SUMS` covers all 21, under their original `~` names.
- `serial-virtio-scsi.log`, `serial-virtio-blk.log`, `serial-ahci.log`: serial consoles of boots a, b and c (CR/NUL stripped, so the line numbers above match).
- `rtfill-virtio9.log`, `rtfill-virtio10.log`: rtfill test output.
- `extra/`: build log, `.buildinfo`/`.changes`, udebs, test-image and boot-test logs, rtfill boot serial logs, and the scripts used.

All VMs halted at the end, no QEMU process is left running, and the temporary test images were deleted.
