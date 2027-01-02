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
# POSIX-compatible HTML to OGG speech script
# Uses pandoc, espeak-ng, ffmpeg and core Perl modules
# Usage: html2ogg.sh [--] file.html
# A completed recording replaces any existing OGG beside the HTML.
# -----------------------------

set -eu

fail() {
	printf '[ERROR] %s\n' "$1" >&2
	exit 1
}

check_output_path() {
	if [ -L "$1" ] || { [ -e "$1" ] && [ ! -f "$1" ]; }; then
		fail "Unsafe output path: $1"
	fi
}

workdir=
cleanup() {
	if [ -n "$workdir" ]; then
		rm -f "$workdir/input.txt" "$workdir/voice.wav" "$workdir/voice.ogg"
		rmdir "$workdir"
	fi
}
trap cleanup 0
trap 'exit 1' HUP INT TERM

parse_args() {
	if [ "${1-}" = -- ]; then
		shift
	fi
	[ "$#" -eq 1 ] || fail "Usage: $0 [--] file.html"
	# A relative input is a literal local path, even when it starts with a dash.
	case $1 in
	/*|./*) html=$1 ;;
	*) html=./$1 ;;
	esac
	case $html in
	*.html|*.htm) ;;
	*) fail "Expected an .html or .htm file" ;;
	esac
	[ -f "$html" ] || fail "File not found: $html"
	name=${html##*/}
	out="${html%/*}/${name%.*}.ogg"
	check_output_path "$out"
}

select_language() {
	echo "Which language do you want the text to be read in?"
	echo "1) Spanish (Spain)"
	echo "2) English (United Kingdom)"
	printf "Choose 1 or 2: "
	read -r choice || fail "Could not read the language selection"
	case $choice in
	1) voice=es-es ;;
	2) voice=en-gb ;;
	*) fail "Invalid option" ;;
	esac
}

create_workspace() {
	base=${TMPDIR:-/tmp}
	case $base in
	/*|./*) ;;
	*) base=./$base ;;
	esac
	workdir=$(mktemp -d "$base/voice-XXXXXXXX") ||
		fail "Could not create temporary directory"
}

publish_recording() {
	# Copy through an exclusive file handle beside the destination.
	# rename replaces a directory entry without opening the old output.
	perl - "$workdir/voice.ogg" "$out" <<'PERL'
use strict;
use warnings;
use File::Basename qw(dirname);
use File::Copy qw(copy);
use File::Temp;

my ( $source, $dest ) = @ARGV;
die "No audio produced\n" unless -s $source;
die "Expected a regular destination\n" if -l $dest || ( -e $dest && !-f $dest );
my $stage = File::Temp->new( DIR => dirname($dest) );
binmode $stage or die "Cannot set binary mode: $!";
copy( $source, $stage ) or die "Cannot stage recording: $!";
my @opened = stat $stage;
close $stage or die "Cannot close recording: $!";
my $path = $stage->filename;
my @named = lstat $path;
die "Recording was replaced\n"
  unless @opened && @named && $opened[0] == $named[0] && $opened[1] == $named[1];
rename $path, $dest or die "Cannot publish recording: $!";
$stage->unlink_on_destroy(0);
PERL
}

convert_html_to_ogg() {
	# Separate commands expose failures that a POSIX pipeline can hide.
	echo "Converting HTML to audio..."
	pandoc -t plain --wrap=none "$html" > "$workdir/input.txt"
	grep -q '[^[:space:]]' "$workdir/input.txt" || fail "No text in $html"
	espeak-ng -v "$voice" -s 140 -p 50 -w "$workdir/voice.wav" \
		< "$workdir/input.txt"
	[ -s "$workdir/voice.wav" ] || fail "Empty speech recording for $html"
	ffmpeg -n -nostdin -loglevel error -i "$workdir/voice.wav" \
		-ac 2 -c:a vorbis -q:a 5 -strict -2 "$workdir/voice.ogg"
	[ -s "$workdir/voice.ogg" ] || fail "Empty OGG for $html"
	check_output_path "$out"
	publish_recording
	printf '[OK] Audio successfully generated: %s\n' "$out"
}

main() {
	parse_args "$@"
	for tool in mktemp perl pandoc espeak-ng ffmpeg grep; do
		command -v "$tool" >/dev/null 2>&1 || fail "$tool is not installed"
	done
	select_language
	create_workspace
	convert_html_to_ogg
}

main "$@"
