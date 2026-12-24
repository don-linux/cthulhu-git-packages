#!/bin/sh
# Install Cthulhu Git from the latest GitHub release, or from a signed APT/DNF
# repository on Debian, Ubuntu and Fedora. POSIX sh.
set -eu

BASE_URL="${CTHULHU_GIT_BASE_URL:-https://github.com/don-linux/Cthulhu-Git/releases/latest/download}"
PACKAGES_URL="${CTHULHU_GIT_PACKAGES_URL:-https://don-linux.github.io/cthulhu-git-packages}"
PORTABLE=0

usage() {
	printf 'Usage: install.sh [--portable]\n' >&2
}

die() {
	printf 'Cthulhu Git: %s\n' "$1" >&2
	exit 1
}

have() {
	command -v "$1" >/dev/null 2>&1
}

# Package managers need root; running as root does not require sudo.
can_root() {
	[ "$(id -u)" -eq 0 ] || have sudo
}

as_root() {
	if [ "$(id -u)" -eq 0 ]; then
		"$@"
	else
		sudo "$@"
	fi
}

while [ "$#" -gt 0 ]; do
	case "$1" in
	--portable) PORTABLE=1 ;;
	-h | --help)
		usage
		exit 0
		;;
	*)
		usage
		die "unknown argument: $1"
		;;
	esac
	shift
done

download() {
	# $1 URL, $2 destination
	if have curl; then
		curl -fsSL -o "$2" "$1"
	elif have wget; then
		wget -q -O "$2" "$1"
	else
		die "need curl or wget to download files"
	fi
}

sha256_of() {
	if have sha256sum; then
		sha256sum "$1" | awk '{ print $1 }'
	elif have shasum; then
		shasum -a 256 "$1" | awk '{ print $1 }'
	else
		die "need sha256sum or shasum to verify downloads"
	fi
}

# Sets EXPECTED_SHA256 from checksums.txt for the given file name.
lookup_checksum() {
	EXPECTED_SHA256="$(awk -v name="$1" '$2 == name || $2 == "*" name { print $1; exit }' "$CHECKSUMS")"
	if [ -z "$EXPECTED_SHA256" ]; then
		die "checksums.txt has no SHA-256 for $1"
	fi
}

verify_or_die() {
	# $1 path, $2 release file name
	lookup_checksum "$2"
	got="$(sha256_of "$1")"
	if [ "$got" != "$EXPECTED_SHA256" ]; then
		rm -f "$1"
		die "SHA-256 mismatch for $2; the download was deleted and nothing was installed"
	fi
}

need_tmpdir() {
	TMPDIR_INSTALL="$(mktemp -d 2>/dev/null || mktemp -d -t cthulhu-git)"
	CHECKSUMS="$TMPDIR_INSTALL/checksums.txt"
}

cleanup() {
	if [ -n "${TMPDIR_INSTALL:-}" ] && [ -d "$TMPDIR_INSTALL" ]; then
		rm -rf "$TMPDIR_INSTALL"
	fi
	if [ -n "${DMG_MOUNT:-}" ] && [ -d "$DMG_MOUNT" ]; then
		hdiutil detach "$DMG_MOUNT" >/dev/null 2>&1 || true
	fi
}

trap cleanup EXIT

fetch_checksums() {
	download "$BASE_URL/checksums.txt" "$CHECKSUMS"
}

linux_arch_and_libc() {
	arch="$(uname -m)"
	if [ "$arch" != "x86_64" ]; then
		die "Linux packages are x86_64 only (this machine is $arch); nothing was installed"
	fi
	libc="$(getconf GNU_LIBC_VERSION 2>/dev/null || true)"
	if [ -z "$libc" ]; then
		die "could not read the glibc version; Cthulhu Git needs glibc 2.39 or newer; nothing was installed"
	fi
	# getconf prints "glibc X.Y"
	glibc_ver="${libc#* }"
	glibc_major="${glibc_ver%%.*}"
	glibc_minor="${glibc_ver#*.}"
	glibc_minor="${glibc_minor%%.*}"
	case "$glibc_major" in
	'' | *[!0-9]*)
		die "could not parse glibc version '$libc'; nothing was installed"
		;;
	esac
	case "$glibc_minor" in
	'' | *[!0-9]*)
		die "could not parse glibc version '$libc'; nothing was installed"
		;;
	esac
	if [ "$glibc_major" -lt 2 ] || { [ "$glibc_major" -eq 2 ] && [ "$glibc_minor" -lt 39 ]; }; then
		die "Cthulhu Git needs glibc 2.39 or newer (this machine has $libc); nothing was installed"
	fi
}

install_apt() {
	have apt-get || return 1
	can_root || return 1
	as_root mkdir -p /etc/apt/keyrings /etc/apt/sources.list.d
	download "$PACKAGES_URL/gpg.key" "$TMPDIR_INSTALL/gpg.key"
	as_root cp "$TMPDIR_INSTALL/gpg.key" /etc/apt/keyrings/cthulhu-git.asc
	as_root chmod 644 /etc/apt/keyrings/cthulhu-git.asc
	# Flat signed repository: the suite is ./ and Signed-By pins the key.
	as_root tee /etc/apt/sources.list.d/cthulhu-git.sources >/dev/null <<EOF
Types: deb
URIs: ${PACKAGES_URL}
Suites: ./
Signed-By: /etc/apt/keyrings/cthulhu-git.asc
EOF
	as_root apt-get update
	as_root apt-get install -y cthulhu-git
}

install_dnf() {
	have dnf || return 1
	can_root || return 1
	# The RPM itself is unsigned so its SHA-256 still matches checksums.txt.
	# dnf verifies the signed repomd.xml, which carries that hash.
	# dnf 5 looks up repo_gpgcheck keys on disk; a remote gpgkey URL is not
	# enough for the first metadata fetch.
	download "$PACKAGES_URL/gpg.key" "$TMPDIR_INSTALL/gpg.key"
	as_root mkdir -p /etc/pki/rpm-gpg
	as_root cp "$TMPDIR_INSTALL/gpg.key" /etc/pki/rpm-gpg/RPM-GPG-KEY-cthulhu-git
	as_root chmod 644 /etc/pki/rpm-gpg/RPM-GPG-KEY-cthulhu-git
	as_root rpm --import /etc/pki/rpm-gpg/RPM-GPG-KEY-cthulhu-git
	as_root tee /etc/yum.repos.d/cthulhu-git.repo >/dev/null <<EOF
[cthulhu-git]
name=Cthulhu Git
baseurl=${PACKAGES_URL}
enabled=1
repo_gpgcheck=1
gpgcheck=0
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-cthulhu-git
EOF
	as_root dnf install -y cthulhu-git
}

install_portable() {
	fetch_checksums
	archive="$TMPDIR_INSTALL/cthulhu-git-linux.tar.gz"
	download "$BASE_URL/cthulhu-git-linux.tar.gz" "$archive"
	verify_or_die "$archive" "cthulhu-git-linux.tar.gz"

	extract="$TMPDIR_INSTALL/extract"
	mkdir -p "$extract"
	tar -xzf "$archive" -C "$extract"
	root="$extract/cthulhu-git-linux"
	if [ ! -x "$root/cthulhu-git" ]; then
		die "the archive did not contain cthulhu-git; nothing was installed"
	fi

	bindir="$HOME/.local/bin"
	sharedir="$HOME/.local/share"
	mkdir -p "$bindir" "$sharedir/applications" "$sharedir/icons"
	cp "$root/cthulhu-git" "$bindir/cthulhu-git"
	chmod 755 "$bindir/cthulhu-git"

	if [ -d "$root/share/icons/hicolor" ]; then
		mkdir -p "$sharedir/icons"
		cp -R "$root/share/icons/hicolor" "$sharedir/icons/"
	fi

	desktop_src="$root/share/applications/cthulhu-git.desktop"
	desktop_dst="$sharedir/applications/cthulhu-git.desktop"
	if [ -f "$desktop_src" ]; then
		# ~/.local/bin is often missing from the desktop PATH, so Exec= is absolute.
		awk -v execpath="$bindir/cthulhu-git" '
			BEGIN { done = 0 }
			/^Exec=/ { print "Exec=" execpath " %f"; done = 1; next }
			{ print }
			END { if (!done) print "Exec=" execpath " %f" }
		' "$desktop_src" >"$desktop_dst"
		chmod 644 "$desktop_dst"
	fi

	printf 'Installed %s\n' "$bindir/cthulhu-git"
	case ":$PATH:" in
	*:"$bindir":*) ;;
	*) printf 'Add %s to PATH to run cthulhu-git from a terminal.\n' "$bindir" ;;
	esac
}

install_macos() {
	need_tmpdir
	fetch_checksums
	dmg="$TMPDIR_INSTALL/cthulhu-git-macos.dmg"
	download "$BASE_URL/cthulhu-git-macos.dmg" "$dmg"
	verify_or_die "$dmg" "cthulhu-git-macos.dmg"

	if have brew; then
		printf 'Homebrew is available: brew install --cask don-linux/tap/cthulhu-git\n'
	fi

	attach_log="$TMPDIR_INSTALL/hdiutil.txt"
	hdiutil attach -nobrowse -readonly "$dmg" >"$attach_log"
	DMG_MOUNT="$(awk '/\/Volumes\// { print substr($0, index($0, "/Volumes/")); exit }' "$attach_log")"
	if [ -z "$DMG_MOUNT" ] || [ ! -d "$DMG_MOUNT/Cthulhu Git.app" ]; then
		die "could not mount the disk image; nothing was installed"
	fi

	dest="/Applications/Cthulhu Git.app"
	if [ -d "$dest" ]; then
		if [ -w /Applications ]; then
			rm -rf "$dest"
		else
			as_root rm -rf "$dest"
		fi
	fi
	if [ -w /Applications ]; then
		ditto "$DMG_MOUNT/Cthulhu Git.app" "$dest"
	else
		as_root ditto "$DMG_MOUNT/Cthulhu Git.app" "$dest"
	fi
	hdiutil detach "$DMG_MOUNT"
	DMG_MOUNT=""
	printf 'Installed %s\n' "$dest"
	printf 'The app is not signed by Apple. The first time, open it from Finder, then go to System Settings → Privacy & Security and click Open Anyway.\n'
	printf 'From a terminal: xattr -dr com.apple.quarantine "/Applications/Cthulhu Git.app"\n'
}

os="$(uname -s)"
case "$os" in
Darwin)
	install_macos
	;;
Linux)
	linux_arch_and_libc
	need_tmpdir
	if [ "$PORTABLE" -eq 0 ] && can_root && have apt-get; then
		install_apt
	elif [ "$PORTABLE" -eq 0 ] && can_root && have dnf; then
		install_dnf
	else
		install_portable
	fi
	;;
*)
	die "unsupported system '$os'; install the Windows packages from the GitHub release; nothing was installed"
	;;
esac
