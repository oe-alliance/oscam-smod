#!/bin/bash
#
# Builds oscam for Linux on several architectures and packs the binaries, named
# oscam_<architecture>, into one 7z archive. Called by the workflow
# .github/workflows/linux-cross.yml.
#
# Usage: linux-cross.sh [architecture...]      (default: all in linux-cross.conf)
#
# Each binary is built with a toolchain of its own (linux-cross.conf). OpenSSL
# and libusb are built for that toolchain first and linked statically, so a
# binary needs nothing on its system but the C library, which has to be at
# least as new as the one of the toolchain.
#
# About private builds with the card list patch see common.sh.

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$here/common.sh"
. "$here/linux-cross.conf"

# The toolchains with the libraries built into them: kept between runs by the workflow
cross_dir=${CROSS_DIR:-$HOME/oscam-cross}
jobs=$(nproc)
if [ $# -gt 0 ]; then
	archs=$*
else
	archs=$ARCHS
fi

# fetch <url> <sha256> <file>
fetch()
{
	curl -fsSL --retry 3 -o "$3" "$1" || die "can't download $1"
	echo "$2  $3" | sha256sum -c --status - || die "wrong checksum: $1"
}

# Unpacks the toolchain of $arch and builds the libraries into its sysroot, unless that has
# been done already. Sets tc (its directory) and sysroot.
setup_toolchain()
{
	tc=$cross_dir/$arch
	if [ ! -f "$tc/.ready" ]; then
		local tmp log
		tmp=$(mktemp -d)
		log=$tmp/build.log

		echo "[$arch] Fetching the toolchain $tc_name"
		rm -rf "$tc"
		mkdir -p "$tc"
		fetch "$BOOTLIN_URL/$tc_dir/tarballs/$tc_name.tar.bz2" "$tc_sha256" "$tmp/toolchain.tar.bz2"
		tar -xjf "$tmp/toolchain.tar.bz2" -C "$tc" --strip-components=1
		rm -f "$tmp/toolchain.tar.bz2"
		[ ! -x "$tc/relocate-sdk.sh" ] || "$tc/relocate-sdk.sh" > /dev/null
		sysroot=$("$tc/bin/${prefix}gcc" -print-sysroot)
		[ -d "$sysroot/usr/include" ] || die "[$arch] the toolchain has no sysroot"

		echo "[$arch] Building OpenSSL $OPENSSL_VERSION"
		fetch "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL_VERSION/openssl-$OPENSSL_VERSION.tar.gz" \
			"$OPENSSL_SHA256" "$tmp/openssl.tar.gz"
		mkdir "$tmp/openssl"
		tar -xzf "$tmp/openssl.tar.gz" -C "$tmp/openssl" --strip-components=1
		# only the libraries, only static, and without the parts that load code at run time
		# shellcheck disable=SC2086
		(cd "$tmp/openssl" \
			&& ./Configure "$openssl_target" --cross-compile-prefix="$tc/bin/$prefix" \
				--prefix=/usr --libdir=lib --openssldir=/etc/ssl \
				no-shared no-tests no-docs no-apps no-engine no-dso no-async no-comp $arch_cflags \
			&& make -j"$jobs" build_libs \
			&& make install_dev DESTDIR="$sysroot") > "$log" 2>&1 || {
			tail -n 40 "$log" >&2
			die "[$arch] OpenSSL doesn't build"
		}

		echo "[$arch] Building libusb $LIBUSB_VERSION"
		fetch "https://github.com/libusb/libusb/releases/download/v$LIBUSB_VERSION/libusb-$LIBUSB_VERSION.tar.bz2" \
			"$LIBUSB_SHA256" "$tmp/libusb.tar.bz2"
		mkdir "$tmp/libusb"
		tar -xjf "$tmp/libusb.tar.bz2" -C "$tmp/libusb" --strip-components=1
		(cd "$tmp/libusb" \
			&& ./configure --host="${prefix%-}" --prefix=/usr --enable-static --disable-shared --disable-udev \
				CC="$tc/bin/${prefix}gcc" CFLAGS="-O2 $arch_cflags" \
			&& make -j"$jobs" \
			&& make install DESTDIR="$sysroot") > "$log" 2>&1 || {
			tail -n 40 "$log" >&2
			die "[$arch] libusb doesn't build"
		}

		rm -rf "$tmp"
		touch "$tc/.ready"
	fi
	sysroot=$("$tc/bin/${prefix}gcc" -print-sysroot)
}

# Runs the binary of $arch: under the emulator, with the libraries of the toolchain
run_binary()
{
	local file=$1
	shift
	if [ -z "$qemu" ]; then
		"$file" "$@"
	else
		# shellcheck disable=SC2086
		$qemu -L "$sysroot" "$file" "$@"
	fi
}

enable_extra_options
apply_cardlist_patch

stage=$(mktemp -d)
details=$(mktemp)

for arch in $archs; do
	arch_settings "$arch" || die "unknown architecture: $arch"
	setup_toolchain

	make_args=(CROSS_DIR="$tc/bin/" CROSS="$prefix" USE_SSL=1 USE_LIBUSB=1 CONF_DIR=/etc/tuxbox/config/oscam)
	[ -z "$arch_cflags" ] || make_args+=(EXTRA_CFLAGS="$arch_cflags")
	# OpenSSL needs 64 bit atomic operations, which 32 bit processors get from libatomic.
	# Given as a file, it is linked statically, and only if something needs it.
	# shellcheck disable=SC2086
	atomic=$("$tc/bin/${prefix}gcc" $arch_cflags -print-file-name=libatomic.a)
	[ ! -f "$atomic" ] || make_args+=(EXTRA_LIBS="$atomic")

	compile_cardlist_quietly "${make_args[@]}"
	echo "[$arch] Building oscam"
	make "${make_args[@]}" -j"$jobs"

	built=$(make_variable OSCAM_BIN "${make_args[@]}")
	[ -n "$built" ] && [ -f "$built" ] || die "[$arch] no oscam binary"
	out=$stage/oscam_$arch
	cp "$built" "$out"

	# Test: it starts and says what it is
	if [ -n "$qemu" ] && ! command -v "${qemu%% *}" > /dev/null 2>&1; then
		die "[$arch] ${qemu%% *} is missing, can't test the binary"
	fi
	run_binary "$out" -V > "$stage/version.txt" 2>&1 || {
		code=$?
		head -n 20 "$stage/version.txt" >&2
		die "[$arch] the binary doesn't start (exit code $code)"
	}
	grep -q '^Version:' "$stage/version.txt" || die "[$arch] the binary starts, but doesn't say its version"

	{
		echo "oscam_$arch"
		echo "  target:      $("$tc/bin/${prefix}gcc" -dumpmachine), $tc_name"
		echo "  processor:   ${arch_cflags:-the default of the toolchain}"
		echo "  needs:       $("$tc/bin/${prefix}readelf" -d "$out" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' | tr '\n' ' ')"
		echo "  glibc:       $("$tc/bin/${prefix}objdump" -T "$out" | grep -o 'GLIBC_[0-9.]*' | sort -u -V | tail -n 1 | sed 's/GLIBC_//') or newer"
		echo "  size:        $(stat -c %s "$out") bytes"
		echo
	} >> "$details"
	# the build information of the last one goes into BUILD.txt; they only differ in the target
	mv "$stage/version.txt" "$details.version"
done

build_version
name=oscam-$smod_version-linux

{
	echo "$name"
	echo
	echo "commit:    $(git rev-parse HEAD)"
	echo "built:     $(date -u '+%Y-%m-%d %H:%M UTC')"
	if [ "$private" = 1 ]; then
		echo "card list: private patch applied"
	else
		echo "card list: as in the repository"
	fi
	echo "libraries: OpenSSL $OPENSSL_VERSION, libusb $LIBUSB_VERSION (inside the binaries)"
	echo
	cat "$details"
	cat "$details.version"
} > "$stage/BUILD.txt"
rm -f "$details" "$details.version"
cat "$stage/BUILD.txt"

archive=upload/$name.7z
pack_archive "$archive" "$stage"
rm -rf "$stage"
set_build_outputs "$archive"
