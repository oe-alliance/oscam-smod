#!/bin/bash
#
# Builds oscam for Windows with Cygwin and packs the binary together with the
# Cygwin DLLs it needs into one 7z archive. Called by the workflow
# .github/workflows/windows-cygwin.yml and meant to run in a Cygwin shell.
#
# About private builds with the card list patch see common.sh.

cygwin=0
case "$(uname -s)" in
	CYGWIN*)
		cygwin=1
		# Cygwin tools only: the runner has other compilers, another make, patch and git in its PATH
		PATH=/usr/bin:$(cygpath "$SYSTEMROOT")/system32
		export PATH
		mkdir -p "$HOME"
		;;
esac

. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

if [ "$cygwin" = 1 ]; then
	# the checkout was made by another git, as another owner
	git config --global --add safe.directory '*'
	# The checkout was made by Git for Windows. Write the files again with this git and
	# without any conversion of line endings: the first run of this job could not apply
	# the card list patch to the checkout as it was, and could after this.
	echo "Files checked out with CRLF instead of LF: $(git ls-files --eol | grep -c 'i/lf *w/crlf' || true)"
	git config core.autocrlf false
	git checkout-index --force --all
fi

make_args=(USE_SSL=1 USE_LIBUSB=1 USE_PCSC=1)

enable_extra_options
apply_cardlist_patch
compile_cardlist_quietly "${make_args[@]}"

echo "Building"
make "${make_args[@]}" -j"$(nproc)"

# The stripped binary, whatever suffix the build gave it
find_bin()
{
	local f
	for f in Distribution/"$1"-*; do
		case "$f" in
			*.debug | *.debug.exe) ;;
			*)
				if [ -f "$f" ]; then
					echo "$f"
					return 0
				fi
				;;
		esac
	done
	return 0
}

echo "Packing"
oscam_bin=$(find_bin oscam)
[ -n "$oscam_bin" ] || die "no oscam binary in Distribution/"
smargo_bin=$(find_bin list_smargo)

# oscam-<version>-<target>, without the ".exe" the Makefile puts into the name
name=$(basename "$oscam_bin")
name=${name//.exe/}

stage=$(mktemp -d)

# Does the binary start at all? Here it still uses the DLLs of this Cygwin installation.
"$oscam_bin" -V > "$stage/version.txt" 2>&1 || {
	code=$?
	cat "$stage/version.txt" >&2
	[ "$cygwin" = 0 ] || cygcheck "$oscam_bin" >&2 || true
	die "the built oscam doesn't start (exit code $code)"
}

cp "$oscam_bin" "$stage/oscam.exe"
[ -z "$smargo_bin" ] || cp "$smargo_bin" "$stage/list_smargo.exe"

if [ "$cygwin" = 1 ]; then
	# The Cygwin DLLs the binaries are linked to
	dlls=$(ldd "$stage"/*.exe | awk '$3 ~ /^\/usr\/bin\/.*\.dll$/ { print $3 }' | sort -u) \
		|| die "can't find out which DLLs the binaries need"
	[ -n "$dlls" ] || die "the binaries need no Cygwin DLL at all, that can't be right"
	for dll in $dlls; do
		cp "$dll" "$stage/"
	done

	# The real test of the package: started by Windows itself, with nothing of Cygwin in the
	# PATH, oscam.exe has to find all it needs next to itself. (Started from this shell it
	# would be a child of another copy of cygwin1.dll, which doesn't work.)
	(cd "$stage" && PATH=$(cygpath "$SYSTEMROOT")/system32 cmd /c 'oscam.exe -V') > "$stage/started.txt" 2>&1 || {
		code=$?
		cat "$stage/started.txt" >&2
		ls -l "$stage" >&2
		cygcheck "$stage/oscam.exe" >&2 || true
		die "the packed oscam.exe doesn't start on its own (exit code $code)"
	}
	rm -f "$stage/started.txt"
fi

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
	if [ "$cygwin" = 1 ]; then
		echo
		echo "Cygwin DLLs:"
		for dll in "$stage"/*.dll; do
			printf '  %-22s %s\n' "$(basename "$dll")" "$(cygcheck -f "/usr/bin/$(basename "$dll")" 2> /dev/null | head -n 1 || true)"
		done
	fi
	echo
	cat "$stage/version.txt"
} > "$stage/BUILD.txt"
rm -f "$stage/version.txt"
cat "$stage/BUILD.txt"

archive=upload/$name.7z
pack_archive "$archive" "$stage"
rm -rf "$stage"
set_build_outputs "$archive"
