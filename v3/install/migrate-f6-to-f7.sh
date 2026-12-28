#!/bin/sh
# migrate-f6-to-f7.sh --check DIR | --build-slices DIR OUTDIR | --apply DIR [-b BACKUP_DIR]
# Pre-flight validator and SD-less atomic RAM migrator from F6 to F7 A/B layout
# (docs/linux-port/plan-f7-partitions.md).
#
# Works identically with OR without an SD card (reads /proc/mtd and /dev/mtd*ro only).
# Strictly read-only in --check mode: verifies the running F6 layout, the F7 package
# images (c66.img DTB, c66rd.gz size/xz, stack.sqfs size/hsqs), the camera's vendor
# squashfs size (<= 28 KiB), and the newest valid TC1CFG settings slot (<= 64 KiB).
#
# Test hooks: M_SYS (default /sys/class/mtd), M_DEV (default /dev),
#             FLASHW (default /mnt/v3/linux66-sd/flashw).

set -u
export LC_ALL=C
SYS="${M_SYS:-/sys/class/mtd}"
DEV="${M_DEV:-/dev}"

F6_STACK_SZ=3747840   # 0x393000
F6_VENDOR_SZ=131072   # 0x020000
F6_CFG_SZ=36864       # 0x009000
F7_STACK_SZ=1896448   # 0x1cf000 (1,852 KiB per slot)
F7_VENDOR_SZ=28672    # 0x007000 (28 KiB)
F7_CFG_SZ=65536       # 0x010000 (64 KiB per slot)
F7_STACKB_HEAD=1851392  # 0x1c4000 (fits inside F6 stack after stack_a)
F7_STACKB_TAIL=45056    # 0x00b000 (44 KiB at start of F6 vendor)
F7_CFGA_HEAD=57344      # 0x00e000 (56 KiB at end of F6 vendor)
F7_CFGA_TAIL=8192       # 0x002000 (8 KiB at start of F6 cfga)
F7_CFGB_HEAD=28672      # 0x007000 (28 KiB at end of F6 cfga)
F7_CFGB_TAIL=36864      # 0x009000 (36 KiB = all of F6 cfgb)
KERNEL_LOAD_MAX=1892352  # 0x1ce000 (U-Boot flashload cap)
INITRD_SZ=2012654

mtd_of() {
	for _d in "$SYS"/mtd[0-9]*; do
		case "$_d" in *ro) continue ;; esac
		[ -r "$_d/name" ] || continue
		[ "$(cat "$_d/name" 2>/dev/null)" = "$1" ] && { echo "${_d##*/}"; return 0; }
	done
	return 1
}

part_sz() {
	_m=$(mtd_of "$1") || return 1
	cat "$SYS/$_m/size" 2>/dev/null
}

fail() { echo "FAIL  $*"; exit 1; }
pass() { echo "PASS  $*"; }

# Read little-endian uint64 bytes_used at offset 40 of a squashfs image
sqfs_bytes_used() {
	dd if="$1" bs=1 skip=40 count=8 2>/dev/null | od -An -tu1 | awk '
		BEGIN { v=0; m=1 }
		{ for (i=1; i<=NF; i++) { v += $i * m; m *= 256 } }
		END { print v }
	'
}

# Print "<seq> <len>" for a TC1CFG slot if header looks valid
cfg_hdr() {
	_h=$(dd if="$1" bs=1 count=64 2>/dev/null | head -n 1)
	case "$_h" in
		TC1CFG\ *) set -- $_h; echo "$2 $3"; return 0 ;;
		*) return 1 ;;
	esac
}

# Write SRC followed by 0xFF padding up to TOTAL bytes into DST
pad_ff() {
	_src=$1; _dst=$2; _total=$3
	_len=$(wc -c < "$_src")
	[ "$_len" -le "$_total" ] || fail "$_src ($_len B) exceeds slot size $_total B"
	cp "$_src" "$_dst" || fail "copy $_src -> $_dst"
	_pad=$((_total - _len))
	if [ "$_pad" -gt 0 ]; then
		head -c "$_pad" /dev/zero | LC_ALL=C tr '\000' '\377' >> "$_dst" || fail "pad $_dst"
	fi
}

# Build the 4 F6-aligned slice images (stack, vendor, cfga, cfgb) that reconstruct F7 byte-for-byte.
# Saves live vendor, cfga, cfgb into OUTDIR first, then writes slice_stack, slice_vendor, slice_cfga, slice_cfgb.
build_slices() {
	_pkg=$1; _out=$2
	mkdir -p "$_out" || fail "mkdir $_out"
	_mv=$(mtd_of vendor) || fail "no vendor"
	_ma=$(mtd_of cfga) || fail "no cfga"
	_mb=$(mtd_of cfgb) || fail "no cfgb"

	# Extract live vendor (<= 28 KiB) and pad to F7_VENDOR_SZ
	dd if="$DEV/${_mv}ro" of="$_out/f7_vendor.raw" bs=4096 count=$((F7_VENDOR_SZ / 4096)) 2>/dev/null || fail "read vendor"
	# Extract live cfga and cfgb (36 KiB each) and pad each to F7_CFG_SZ (64 KiB)
	dd if="$DEV/${_ma}ro" of="$_out/live_cfga.raw" bs=4096 count=$((F6_CFG_SZ / 4096)) 2>/dev/null || fail "read cfga"
	dd if="$DEV/${_mb}ro" of="$_out/live_cfgb.raw" bs=4096 count=$((F6_CFG_SZ / 4096)) 2>/dev/null || fail "read cfgb"
	pad_ff "$_out/live_cfga.raw" "$_out/f7_cfga.bin" "$F7_CFG_SZ"
	pad_ff "$_out/live_cfgb.raw" "$_out/f7_cfgb.bin" "$F7_CFG_SZ"
	rm -f "$_out/live_cfga.raw" "$_out/live_cfgb.raw"

	# Build F7 stack_a/stack_b padded helper slices (without holding both 1.85 MiB copies + 3.7 MiB simultaneously on RAM)
	_ss=$(wc -c < "$_pkg/stack.sqfs")
	[ "$_ss" -le "$F7_STACK_SZ" ] || fail "stack.sqfs $_ss B > F7 $F7_STACK_SZ B"

	# slice_cfgb (36 KiB) = last 36 KiB of f7_cfgb
	dd if="$_out/f7_cfgb.bin" of="$_out/slice_cfgb.bin" bs=4096 skip=$((F7_CFGB_HEAD / 4096)) count=$((F7_CFGB_TAIL / 4096)) 2>/dev/null || fail "slice_cfgb"
	# slice_cfga (36 KiB) = last 8 KiB of f7_cfga + first 28 KiB of f7_cfgb
	{
		dd if="$_out/f7_cfga.bin" bs=4096 skip=$((F7_CFGA_HEAD / 4096)) count=$((F7_CFGA_TAIL / 4096)) 2>/dev/null
		dd if="$_out/f7_cfgb.bin" bs=4096 count=$((F7_CFGB_HEAD / 4096)) 2>/dev/null
	} > "$_out/slice_cfga.bin" || fail "slice_cfga"
	rm -f "$_out/f7_cfgb.bin"

	# slice_vendor (128 KiB) = last 44 KiB of stack_b + 28 KiB f7_vendor + first 56 KiB of f7_cfga
	{
		if [ "$_ss" -gt "$F7_STACKB_HEAD" ]; then
			_tail_len=$((_ss - F7_STACKB_HEAD))
			dd if="$_pkg/stack.sqfs" bs=1 skip="$F7_STACKB_HEAD" count="$_tail_len" 2>/dev/null
			head -c $((F7_STACKB_TAIL - _tail_len)) /dev/zero | tr '\000' '\377'
		else
			head -c "$F7_STACKB_TAIL" /dev/zero | tr '\000' '\377'
		fi
		cat "$_out/f7_vendor.raw"
		dd if="$_out/f7_cfga.bin" bs=4096 count=$((F7_CFGA_HEAD / 4096)) 2>/dev/null
	} > "$_out/slice_vendor.bin" || fail "slice_vendor"
	rm -f "$_out/f7_vendor.raw" "$_out/f7_cfga.bin"

	# slice_stack (3,747,840 B) = stack_a (padded to F7_STACK_SZ) + first F7_STACKB_HEAD bytes of stack_b (padded)
	{
		cat "$_pkg/stack.sqfs"
		head -c $((F7_STACK_SZ - _ss)) /dev/zero | tr '\000' '\377'
		if [ "$_ss" -le "$F7_STACKB_HEAD" ]; then
			cat "$_pkg/stack.sqfs"
			head -c $((F7_STACKB_HEAD - _ss)) /dev/zero | tr '\000' '\377'
		else
			dd if="$_pkg/stack.sqfs" bs=4096 count=$((F7_STACKB_HEAD / 4096)) 2>/dev/null
		fi
	} > "$_out/slice_stack.bin" || fail "slice_stack"

	# Strict byte-size check before anything can ever be written
	[ "$(wc -c < "$_out/slice_stack.bin")" -eq "$F6_STACK_SZ" ] || fail "slice_stack size mismatch"
	[ "$(wc -c < "$_out/slice_vendor.bin")" -eq "$F6_VENDOR_SZ" ] || fail "slice_vendor size mismatch"
	[ "$(wc -c < "$_out/slice_cfga.bin")" -eq "$F6_CFG_SZ" ] || fail "slice_cfga size mismatch"
	[ "$(wc -c < "$_out/slice_cfgb.bin")" -eq "$F6_CFG_SZ" ] || fail "slice_cfgb size mismatch"
}

check_only() {
	D=$1
	# 1. Running flash layout must be F6 (never touch an already-F7 or unknown layout)
	ms=$(mtd_of stack) || fail "no F6 'stack' partition in $SYS"
	mv=$(mtd_of vendor) || fail "no 'vendor' partition in $SYS"
	ma=$(mtd_of cfga) || fail "no 'cfga' partition in $SYS"
	mb=$(mtd_of cfgb) || fail "no 'cfgb' partition in $SYS"
	[ "$(part_sz stack)" = "$F6_STACK_SZ" ] || fail "stack size $(part_sz stack) != F6 $F6_STACK_SZ"
	[ "$(part_sz vendor)" = "$F6_VENDOR_SZ" ] || fail "vendor size $(part_sz vendor) != F6 $F6_VENDOR_SZ"
	[ "$(part_sz cfga)" = "$F6_CFG_SZ" ] || fail "cfga size $(part_sz cfga) != F6 $F6_CFG_SZ"
	[ "$(part_sz cfgb)" = "$F6_CFG_SZ" ] || fail "cfgb size $(part_sz cfgb) != F6 $F6_CFG_SZ"
	pass "running layout is F6 (stack=$ms vendor=$mv cfga=$ma cfgb=$mb)"

	# 2. Check package files exist and fit F7
	for f in c66.img c66rd.gz stack.sqfs; do
		[ -f "$D/$f" ] || fail "missing $D/$f"
	done

	ks=$(wc -c < "$D/c66.img")
	[ "$ks" -le "$KERNEL_LOAD_MAX" ] || fail "c66.img $ks B > U-Boot flashload cap $KERNEL_LOAD_MAX B"
	for pat in partition@43b000 partition@60a000 partition@7d9000 partition@7e0000 partition@7f0000 stack_a stack_b; do
		grep -qa "$pat" "$D/c66.img" || fail "c66.img DTB missing $pat"
	done
	for old in partition@7ce000 partition@7ee000 partition@7f7000; do
		grep -qa "$old" "$D/c66.img" && fail "c66.img DTB still contains F6 $old"
	done
	pass "c66.img verified F7 ($ks B <= $KERNEL_LOAD_MAX B)"

	rs=$(wc -c < "$D/c66rd.gz")
	[ "$rs" -eq "$INITRD_SZ" ] || fail "c66rd.gz $rs B != INITRD_SZ $INITRD_SZ"
	dd if="$D/c66rd.gz" bs=1 count=6 2>/dev/null | od -An -tx1 | tr -s ' ' | grep -q 'fd 37 7a 58 5a 00' ||
		fail "c66rd.gz is not an xz image"
	pass "c66rd.gz verified ($rs B, xz)"

	ss=$(wc -c < "$D/stack.sqfs")
	[ "$ss" -le "$F7_STACK_SZ" ] || fail "stack.sqfs $ss B > F7 slot $F7_STACK_SZ B"
	[ "$(dd if="$D/stack.sqfs" bs=1 count=4 2>/dev/null)" = "hsqs" ] || fail "stack.sqfs is not squashfs"
	pass "stack.sqfs fits F7 A/B slot ($ss / $F7_STACK_SZ B, free $((F7_STACK_SZ - ss)) B)"

	# 3. Check live vendor fits F7 28 KiB (must hold a valid squashfs header so isp.conf survives migration)
	vmagic=$(dd if="$DEV/${mv}ro" bs=1 count=4 2>/dev/null)
	[ "$vmagic" = "hsqs" ] || fail "vendor partition ($mv) has no squashfs header (legacy isp.conf may still be at stack+0x2b3000; move it to vendor before migrating to F7)"
	vused=$(sqfs_bytes_used "$DEV/${mv}ro")
	[ -n "$vused" ] && [ "$vused" -le "$F7_VENDOR_SZ" ] ||
		fail "vendor squashfs ($vused B) exceeds F7 limit ($F7_VENDOR_SZ B)"
	pass "vendor squashfs fits F7 ($vused / $F7_VENDOR_SZ B)"

	# 4. Check live cfga/cfgb TC1CFG headers fit F7 64 KiB
	cfg_ok=0
	for slot in "$ma:cfga" "$mb:cfgb"; do
		m="${slot%%:*}"; n="${slot#*:}"
		if info=$(cfg_hdr "$DEV/${m}ro"); then
			set -- $info
			[ "$2" -le "$F7_CFG_SZ" ] || fail "$n payload $2 B > F7 $F7_CFG_SZ B"
			pass "$n TC1CFG valid (seq=$1 len=$2 B / $F7_CFG_SZ B)"
			cfg_ok=1
		fi
	done
	[ "$cfg_ok" = 1 ] || fail "neither cfga nor cfgb has a valid TC1CFG header"

	echo "RESULT: READY FOR F7 (no SD card required)"
}

cmd="${1:-}"
D="${2:-}"
case "$cmd" in
--check)
	[ -n "$D" ] && [ -d "$D" ] || { echo "usage: migrate-f6-to-f7.sh --check <f7-package-dir>" >&2; exit 2; }
	check_only "$D" ;;
--build-slices)
	OUT="${3:-}"
	[ -n "$D" ] && [ -d "$D" ] && [ -n "$OUT" ] || { echo "usage: migrate-f6-to-f7.sh --build-slices <f7-package-dir> <outdir>" >&2; exit 2; }
	check_only "$D"
	build_slices "$D" "$OUT"
	echo "RESULT: SLICES BUILT in $OUT" ;;
--apply)
	[ -n "$D" ] && [ -d "$D" ] || { echo "usage: migrate-f6-to-f7.sh --apply <f7-package-dir> [-b <backup-dir>]" >&2; exit 2; }
	BKDIR=
	if [ "${3:-}" = "-b" ] && [ -n "${4:-}" ]; then BKDIR="$4"; fi
	if [ -z "$BKDIR" ] && [ "${MIGRATE_F7_NOBACKUP:-0}" != 1 ]; then
		fail "pass -b <backup-dir> or set MIGRATE_F7_NOBACKUP=1 to confirm migration without backup"
	fi
	check_only "$D"
	# Copy tools into RAM so rewriting F6 stack never disrupts the running script
	R=/tmp/migf7; rm -rf "$R"; mkdir -p "$R/slices"
	FLASHW_BIN="${FLASHW:-/mnt/v3/linux66-sd/flashw}"
	cp "$FLASHW_BIN" "$R/flashw" || fail "cannot copy flashw to RAM"
	echo "INFO  building F7-aligned slices in RAM ($R/slices)"
	build_slices "$D" "$R/slices"

	# Stop services and cfg-persist so flash is quiet during repartition write
	sh /mnt/scripts/housekeeper.sh stop >/dev/null 2>&1 || true
	for s in recording motion-detection auto-night-detection; do sh /mnt/controlscripts/$s halt >/dev/null 2>&1 || true; done
	for s in rtsp-h26x mqtt-bridge onvif; do sh /mnt/controlscripts/$s stop >/dev/null 2>&1 || true; done
	killall tc100_rtsp tc100-onvifd crond 2>/dev/null || true
	for p in $(ps 2>/dev/null | awk '/cfg-persist daemon/ && !/awk/ { print $1 }'); do kill "$p" 2>/dev/null || true; done
	sync; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null || true

	BKARG=; [ -n "$BKDIR" ] && BKARG="-b $BKDIR"
	for item in "cfgb:$R/slices/slice_cfgb.bin" "cfga:$R/slices/slice_cfga.bin" "vendor:$R/slices/slice_vendor.bin" "stack:$R/slices/slice_stack.bin" "initrd:$D/c66rd.gz" "kernel:$D/c66.img"; do
		_part="${item%%:*}"; _file="${item#*:}"
		_md5=$(md5sum < "$_file" | cut -d' ' -f1)
		echo "INFO  writing $_part ($(wc -c < "$_file") B, md5 $_md5)"
		FLASHW_ALLOW="cfgb cfga vendor stack initrd kernel" sh "$R/flashw" -m "$_md5" $BKARG "$_part" "$_file" || fail "flashw failed on $_part"
		rm -f "$R/slices/slice_${_part}.bin"
	done
	sync; sleep 2
	echo "RESULT: MIGRATED TO F7 A/B, REBOOTING"
	reboot ;;
*)
	echo "usage: migrate-f6-to-f7.sh --check <f7-package-dir> | --build-slices <f7-package-dir> <outdir> | --apply <f7-package-dir> [-b <backup-dir>]" >&2
	exit 2 ;;
esac
