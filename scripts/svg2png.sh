#!/bin/sh

# Copyright (c) 2025-2026, David Uhden Collado
#
# Permission to use, copy, modify, and distribute this software for any
# purpose with or without fee is hereby granted, provided that the above
# copyright notice and this permission notice appear in all copies.
#
# THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL
# WARRANTIES WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED
# WARRANTIES OF MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE
# AUTHOR BE LIABLE FOR ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL
# DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA
# OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER
# TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR
# PERFORMANCE OF THIS SOFTWARE.
# -----------------------------
# POSIX-compatible SVG to PNG conversion script
# Uses rsvg-convert
# Usage: svg2png.sh [directory | file.svg]
#        svg2png.sh --replace file.svg
# The default width is 500 pixels, or 1000 for logo.svg. A single SVG
# directive on its own line sets a width (<!-- svg2png: width=80 -->)
# or opts out of directory scans (<!-- svg2png: skip -->).
# -----------------------------

set -eu

fail() {
	printf '[ERROR] %s\n' "$1" >&2
	exit 1
}

usage() {
	fail "Usage: $0 [directory | file.svg] or $0 --replace file.svg"
}

check_output_path() {
	if [ -L "$1" ] || { [ -e "$1" ] && [ ! -f "$1" ]; }; then
		fail "Unsafe output path: $1"
	fi
}

workdir=
cleanup() {
	if [ -n "$workdir" ]; then
		rm -f "$workdir/$image_name"
		rmdir "$workdir"
		workdir=
	fi
}
trap cleanup 0
trap 'exit 1' HUP INT TERM

convert_one_svg() {
	# A relative path may start with a dash.
	case $1 in
	/*|./*) svg=$1 ;;
	*) svg=./$1 ;;
	esac
	case $svg in
	*.svg) ;;
	*) usage ;;
	esac
	[ -f "$svg" ] || fail "File not found: $svg"
	png=${svg%.svg}.png
	image_name=${png##*/}
	check_output_path "$png"
	if [ -e "$png" ] && [ "$mode" != replace ]; then
		printf '[SKIP] Skipping (already exists): %s\n' "$png"
		return 0
	fi

	directive=$(LC_ALL=C sed -n \
		's/^[[:space:]]*<!-- svg2png: \(.*\) -->[[:space:]]*$/\1/p' "$svg")
	# Keep the author's SVG untouched and match the Open Graph dimensions
	# even when exporting from within images/ or rebuilding missing PNGs.
	case ${svg##*/} in
	logo.svg) width=1000 ;;
	*) width=500 ;;
	esac
	case $directive in
	'') ;;
	skip)
		if [ "$mode" = batch ]; then
			printf '[SKIP] SVG only: %s\n' "$svg"
			return 0
		fi
		;;
	width=*)
		width=${directive#width=}
		case $width in
		''|0*|*[!0-9]*) fail "Invalid PNG width in $svg" ;;
		esac
		;;
	*) fail "Invalid or repeated svg2png directive in $svg" ;;
	esac

	printf 'Converting: %s -> %s\n' "$svg" "$png"
	workdir=$(mktemp -d "${svg%/*}/.svg2png.XXXXXXXXXX")
	rsvg-convert --width="$width" --format=png \
		--output="$workdir/$image_name" "$svg"
	[ -s "$workdir/$image_name" ] || fail "Empty PNG for $svg"

	# Stage under the final name and pass the parent directory explicitly.
	# A directory appearing at the PNG path cannot redirect the export.
	# Without --replace, a concurrent export also makes the hard link fail.
	check_output_path "$png"
	if [ "$mode" = replace ]; then
		mv -f "$workdir/$image_name" "${png%/*}/"
	else
		ln "$workdir/$image_name" "${png%/*}/"
	fi
	cleanup
}

main() {
	mode=single
	case ${1-} in
	--replace) mode=replace; shift ;;
	--batch) mode='batch'; shift ;;
	esac
	if [ "$mode" != batch ] && [ "${1-}" = -- ]; then
		shift
		[ "$#" -eq 1 ] || usage
	fi
	for tool in rsvg-convert mktemp sed; do
		command -v "$tool" >/dev/null 2>&1 || fail "$tool is not installed"
	done

	if [ "$mode" = batch ]; then
		# Internal mode for find. Keep names intact, including newlines.
		[ "$#" -gt 0 ] || usage
		for file in "$@"; do
			convert_one_svg "$file"
		done
		return
	fi

	[ "$#" -le 1 ] || usage
	[ "$mode" != replace ] || [ "$#" -eq 1 ] || usage
	path=${1-.}
	[ -n "$path" ] || usage
	if [ -d "$path" ]; then
		[ "$mode" = single ] || usage
		case $path in
		/*|./*) ;;
		*) path=./$path ;;
		esac
		# With {} +, find reports both traversal and conversion failures.
		find -H "$path" -type f -name '*.svg' -exec sh "$0" --batch {} +
	else
		convert_one_svg "$path"
	fi
}

main "$@"
