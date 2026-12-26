# Shared by the build scripts in this directory. Sourced, not run.
#
# Private builds: the card list patch holds card keys and is not part of this
# repository. If the secret CARDLIST_PATCH (the patch, gzip + base64) is set,
# it is applied before the build. A binary built that way contains these keys,
# so its archive is encrypted with the secret PACKAGE_PASSWORD.
#
# Nothing of the patch may get into the log: no command here prints it, and
# cardlist.c is compiled with the compiler output hidden, because compiler
# messages quote source lines.

set -Eeuo pipefail

die()
{
	echo "error: $*" >&2
	exit 1
}

# No silent end: say where it stopped (the line only, commands can contain secrets)
trap 'echo "error: stopped in line $LINENO of ${BASH_SOURCE[0]##*/}" >&2' ERR

# The runner images have the Android NDK installed and say so in the environment. The Makefile
# takes these variables for an Android build and then doesn't link the built-in SoftCam.Key,
# which the code still expects: undefined references to _binary_SoftCam_Key_start.
unset ANDROID_NDK ANDROID_STANDALONE_TOOLCHAIN

# Take the secrets out of the environment of everything that is started from here
cardlist_patch=${CARDLIST_PATCH:-}
package_password=${PACKAGE_PASSWORD:-}
unset CARDLIST_PATCH PACKAGE_PASSWORD
# as typed, without a line end the form may have added
package_password=${package_password%$'\n'}
package_password=${package_password%$'\r'}

private=0
if [ -n "$cardlist_patch" ]; then
	[ -n "$package_password" ] || die "CARDLIST_PATCH is set, but PACKAGE_PASSWORD is not: not building a package with the card list in it"
	private=1
fi

# What these builds have in addition to the configuration in the repository
enable_extra_options()
{
	./config.sh --enable LCDSUPPORT LEDSUPPORT > /dev/null
}

# Applies the card list patch to the work tree, if this is a private build
apply_cardlist_patch()
{
	[ "$private" = 1 ] || return 0
	echo "Applying the card list patch"
	local patch_file status=0
	patch_file=$(mktemp)
	if ! printf '%s' "$cardlist_patch" | base64 -d 2> /dev/null | gunzip > "$patch_file" 2> /dev/null; then
		rm -f "$patch_file"
		die "CARDLIST_PATCH can't be decoded (expected: the patch, gzip, then base64)"
	fi
	# try it first: a patch that fails half way leaves parts of itself in reject files
	if ! patch -p1 -s --dry-run < "$patch_file" > /dev/null 2>&1; then
		rm -f "$patch_file"
		die "the card list patch doesn't apply to this source (cardlist.c: $(git ls-files --eol cardlist.c | tr -s ' \t' ' '))"
	fi
	patch -p1 -s --no-backup-if-mismatch < "$patch_file" > /dev/null 2>&1 || status=$?
	rm -f "$patch_file"
	[ "$status" = 0 ] || die "the card list patch doesn't apply to this source"
}

# make_variable <name> <make arguments>: the value the Makefile gives a variable
make_variable()
{
	local name=$1
	shift
	make "$@" -pn 2> /dev/null | sed -n "s/^$name := //p" | head -n 1 || true
}

# compile_cardlist_quietly <make arguments>: in a private build, compiles cardlist.c for the
# build these arguments describe, with the compiler output hidden. The build that follows
# finds the object up to date.
compile_cardlist_quietly()
{
	[ "$private" = 1 ] || return 0
	echo "Compiling cardlist.c (compiler output hidden)"
	local objdir
	objdir=$(make_variable OBJDIR "$@")
	[ -n "$objdir" ] || die "can't find out the object directory"
	mkdir -p "$objdir"
	make "$@" "$objdir/cardlist.o" > /dev/null 2>&1 || die "cardlist.c doesn't compile with the patch"
}

# pack_archive <archive> <directory>: packs the files of the directory into a 7z archive,
# encrypted (the file names too) if this is a private build
pack_archive()
{
	local archive=$1 dir=$2 log options=()
	[ "$private" = 0 ] || options=(-mhe=on -p"$package_password")
	mkdir -p "$(dirname "$archive")"
	rm -f "$archive"
	log=$(mktemp)
	# Run from here, not from inside the directory: on Cygwin a program started there loads
	# the copy of cygwin1.dll that lies in it instead of the one of the installation, and
	# dies without a word.
	if ! 7z a -t7z ${options[@]+"${options[@]}"} "$archive" "$dir"/* > "$log" 2>&1; then
		cat "$log" >&2
		rm -f "$log"
		die "7z failed"
	fi
	rm -f "$log"
	if [ "$private" = 1 ]; then
		7z t -p"$package_password" "$archive" > /dev/null 2>&1 || die "the archive can't be read back"
		echo "Packed and encrypted: $archive"
	else
		echo "Packed: $archive"
	fi
}

# build_version: sets smod_version, e.g. 2.26.12-12091-802+git+13630+c0e2a2f (as in the names
# the Makefile gives the binaries), and release_tag, the tag of the release this build goes to
build_version()
{
	local rev
	rev=$(./config.sh --oscam-revision | cut -d '+' -f 1-3) # git+<number of commits>+<commit>
	smod_version=$(./config.sh --oscam-version)+$rev
	release_tag=build-$(echo "$rev" | cut -d '+' -f 2)-$(echo "$rev" | cut -d '+' -f 3)
}

# set_build_outputs <archive>: what the workflow needs to upload the archive and to add it
# to the release of this build
set_build_outputs()
{
	build_version
	set_output archive "$1"
	set_output file "$(basename "$1")"
	set_output version "$smod_version"
	set_output tag "$release_tag"
}

# set_output <name> <value>: an output of the workflow step
set_output()
{
	[ -n "${GITHUB_OUTPUT:-}" ] || return 0
	local file=$GITHUB_OUTPUT
	case "$(uname -s)" in
		CYGWIN*) file=$(cygpath -u "$file") ;;
	esac
	echo "$1=$2" >> "$file"
}
