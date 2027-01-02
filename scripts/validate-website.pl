#!/usr/bin/env perl

# Copyright (c) 2025-2026, David Uhden Collado
#
# Permission to use, copy, modify, and distribute this software
# for any purpose with or without fee is hereby granted, provided
# that the above copyright notice and this permission notice
# appear in all copies.
#
# THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL
# WARRANTIES WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED
# WARRANTIES OF MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE
# AUTHOR BE LIABLE FOR ANY SPECIAL, DIRECT, INDIRECT, OR
# CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM
# LOSS OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT,
# NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF OR IN
# CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
#
# Format and validate website files with these tools:
#   - tidy       : HTML format + basic validation
#   - xmllint    : XML/SVG format + well-formedness check
#   - dprint     : CSS/JS/JSON formatting (except on OpenBSD)
#   - jq         : JSON formatting + parse check
#
# Usage:
#   validate-website.pl [--root DIR] [--apply|--check]
#                       [--check-links] [--check-links-external]
#                       [--check-all] [--check-spelling]
#                       [--verbose]
#
# Modes:
#   --apply   Format in place; also validate
#   --check   Do not modify files; fail if formatting
#             would change and/or validation fails
#
# Exit codes:
#   0  OK
#   2  Formatting needed (in --check) and/or validation
#      errors
#   1  Tooling/usage error
#
# Notes on "validation":
#   - HTML: tidy errors and warnings fail validation, except for
#     tidy 5.8's specific aria-current warning.
#   - XML/SVG: xmllint --noout validates well-formedness;
#     formatting uses xmllint --format.
#   - CSS/JS/JSON: dprint checks formatting with pinned plugins.
#     jq also parses JSON on every supported platform.

use strict;
use warnings;

use File::Basename qw(basename dirname);
use File::Spec;
use FindBin qw($RealBin);
use lib $RealBin;
use SiteLinks ();
use File::Find;
use File::Glob qw(bsd_glob);
use Cwd          qw(abs_path);
use Getopt::Long qw(GetOptions);
use File::Temp   qw(tempfile);
use IO::Select;
use IPC::Open3 qw(open3);
use POSIX      qw(uname);
use Symbol     qw(gensym);

# -------------------------
# Options
# -------------------------
my $script_path = abs_path($0);
die_tool('Could not resolve script path') unless defined $script_path;
my $script_dir   = dirname($script_path);
my $default_root = File::Spec->catdir( $script_dir, '..' );

my $root_dir       = $default_root;
my $mode_apply     = 1;               # default: apply formatting
my $check_links    = 0;               # optional: check/fix links
my $check_spelling = 0;               # optional: check visible HTML text
my $check_all      = 0;               # optional: run every available check
my $want_external  = 0;               # explicit --check-links-external
my $verbose        = 0;
my $external_links = 0;               # resolved after option parsing

my %spelling_dictionary      = ( en => 'en_US', es => 'es_ES' );
my $spelling_dictionary_list = join( ', ', sort values %spelling_dictionary );
my $spelling_personal_list =
  join( ' or ', map { ".hunspell/$_" } sort values %spelling_dictionary );

sub usage {
    my ($status) = @_;
    $status //= 1;
    my $stream = $status ? \*STDERR : \*STDOUT;
    print {$stream} <<"USAGE";
Usage:
  $0 [--root DIR] [--apply|--check] [--check-links]
     [--check-links-external] [--check-all]
     [--check-spelling] [--verbose]

Modes:
  --apply         Format in place and validate (default)
  --check         Do not modify files (same as --noapply).
                  Fail on formatting differences or validation errors.

Options:
  --root DIR      Root directory to scan
                  (default: ../ relative to this script)
  --check-links   Check internal links, write a temporary report
                  and (in --apply) try to auto-fix them.
  --check-links-external
                  Check public HTTP(S) links over direct connections.
                  Implies --check-links. Proxies are refused. Report
                  redirects without rewriting external references.
  --check-all     Run formatting/validation, internal link
                  checking, the t/ regression suite (prove), and
                  optional linters (vnu, stylelint, shellcheck,
                  sh -n, perlcritic, node, actionlint, htmltest,
                  lychee) when installed. Implies --check. Spelling
                  and external-link checks remain opt-in.
  --check-spelling
                  Check visible HTML text with the dictionary
                  selected from the document's lang attribute.
                  Configured dictionaries: $spelling_dictionary_list. This
                  check is read-only. Add --check to keep the
                  formatter read-only too. Project terms are in
                  docs/spelling/ by dictionary name.
                  Extra personal words can be listed in
                  $spelling_personal_list, one word per line.
  --verbose       Print extra info
  --help          Display this message and exit

Dependencies by file type:
  tidy            HTML formatting + validation
  xmllint         XML/SVG formatting + validation
  dprint          CSS/JS/JSON formatting (except on OpenBSD)
  jq              JSON formatting + validation
  curl            Only for --check-links-external
  hunspell        Spell checking when --check-spelling is used;
                  each configured dictionary is required
  Optional for --check-all: prove, vnu, stylelint, shellcheck,
                  perlcritic, node, actionlint, htmltest, lychee
                  (missing tools are reported and
                  skipped, never fatal).

Exit codes:
  0  OK
  2  Formatting needed (in --check) and/or validation
     errors
  1  Tooling/usage error
USAGE
    exit $status;
}

GetOptions(
    'help'                  => sub { usage(0) },
    'root=s'                => \$root_dir,
    'apply!'                => \$mode_apply,
    'check!'                => sub { $mode_apply = $_[1] ? 0 : 1 },
    'check-links!'          => \$check_links,
    'check-links-external!' => \$want_external,
    'check-all!'            => \$check_all,
    'check-spelling!'       => \$check_spelling,
    'verbose!'              => \$verbose,
) or usage();
usage() if @ARGV;

if ($check_all) {
    $mode_apply  = 0;
    $check_links = 1;
}
$check_links    = 1 if $want_external;
$external_links = $want_external;

# Normalize the root directory to a canonical absolute
# path where possible. This avoids leaving `..` segments
# (e.g. scripts/..) which can lead to tools like `dprint`
# failing canonicalization (see CI errors).
my $abs_root = abs_path($root_dir);
if ( defined $abs_root && length $abs_root ) {
    $root_dir = $abs_root;
}

die_tool("Root is not a directory: $root_dir") unless -d $root_dir;

# -------------------------
# Logging
# -------------------------

sub logi { print "[INFO] $_[0]\n"; }

sub logw {
    print {*STDERR} "[WARN] $_[0]\n";
}

sub loge {
    print {*STDERR} "[ERROR] $_[0]\n";
}

my ($os_name) = uname();
$os_name = "" unless defined $os_name;
my $is_openbsd = ( $os_name eq "OpenBSD" ) ? 1 : 0;

sub die_tool {
    my ($msg) = @_;
    loge($msg);
    exit 1;
}

# -------------------------
# Helpers
# -------------------------
sub have_cmd {
    my ($cmd) = @_;
    return 0 unless defined $cmd && length $cmd;
    for my $dir ( split /:/, ( $ENV{PATH} // "" ) ) {
        my $p = File::Spec->catfile( $dir, $cmd );
        return 1 if -f $p && -x $p;
    }
    return 0;
}

sub require_cmd {
    my ( $cmd, $why ) = @_;
    have_cmd($cmd)
      or die_tool("Required tool '$cmd' not found in PATH ($why).");
}

sub run_cmd {
    my (@cmd) = @_;
    print "[cmd] @cmd\n" if $verbose;
    system(@cmd);
    return 0 if $? == -1;
    return 0 if $? & 127;
    return ( ( $? >> 8 ) == 0 ) ? 1 : 0;
}

sub run_capture {
    my (@cmd) = @_;
    # Redirect targets can contain private query parameters.
    print "[cmd] @cmd\n" if $verbose && $cmd[0] ne 'curl';

    my $err = gensym;
    my $pid = open3( undef, my $out, $err, @cmd );

    # Read stdout and stderr concurrently. Reading one pipe to EOF
    # before the other can deadlock when a child fills the second
    # pipe while we are still draining the first.
    my $sel    = IO::Select->new( $out, $err );
    my %which  = ( fileno($out) => "out", fileno($err) => "err" );
    my $stdout = "";
    my $stderr = "";
    while ( my @ready = $sel->can_read ) {
        for my $fh (@ready) {
            my $buf = "";
            my $n   = sysread( $fh, $buf, 65_536 );
            if ( !defined $n || $n == 0 ) {
                $sel->remove($fh);
                next;
            }
            if ( $which{ fileno($fh) } eq "out" ) {
                $stdout .= $buf;
            }
            else {
                $stderr .= $buf;
            }
        }
    }

    waitpid( $pid, 0 ) == -1 and die_tool("waitpid failed: $!");
    my $rc = ( $? & 127 ) ? 128 + ( $? & 127 ) : ( $? >> 8 );

    return ( $rc, $stdout, $stderr );
}

sub read_all {
    my ($path) = @_;
    open my $fh, '<:raw', $path or return;
    local $/ = undef;
    my $c = <$fh>;
    return unless defined $c;
    return unless close $fh;
    return $c;
}

sub write_all {
    my ( $path, $content ) = @_;
    my $dir = dirname($path);
    my $mode;
    if ( -e $path ) {
        $mode = ( stat($path) )[2] & 07777;
    }
    else {
        my $mask = umask;
        umask $mask;
        $mode = 0666 & ~$mask;
    }

    my ( $fh, $tmp ) = tempfile( '.tmp-XXXXXX', DIR => $dir, UNLINK => 0 );
    return 0 if !$fh;
    if ( !binmode( $fh, ':raw' ) || !print {$fh} $content ) {
        unlink $tmp;
        return 0;
    }
    if ( !close $fh ) {
        unlink $tmp;
        return 0;
    }
    if ( defined $mode && !chmod $mode, $tmp ) {
        unlink $tmp;
        return 0;
    }
    if ( !rename $tmp, $path ) {
        unlink $tmp;
        return 0;
    }
    return 1;
}

sub chunked {
    my ( $aref, $size ) = @_;
    return if !defined $size || $size < 1;

    my @remaining = @{$aref};
    my @chunks;
    while (@remaining) {
        push @chunks, [ splice @remaining, 0, $size ];
    }
    return @chunks;
}

sub make_tmp_file_in_tmp {
    my ( $suffix, $content ) = @_;

    my ( $base, $ext ) = ( $suffix, "" );
    if ( $suffix =~ /^(.*)(\.[^.]*)$/ ) {
        $base = $1;
        $ext  = $2;
    }
    $base =~ s/^\./-/;

    # File::Temp requires the TEMPLATE to end with at
    # least 4 'X' characters. Place extension via SUFFIX
    # to keep TEMPLATE ending in Xs.
    my $template = "validate-website${base}-XXXXXX";

    my $tmp_dir = File::Spec->tmpdir();
    $tmp_dir = $root_dir if !-d $tmp_dir || !-w $tmp_dir;

    my ( $fh, $path ) = tempfile(
        $template,
        DIR    => $tmp_dir,
        SUFFIX => $ext,
        UNLINK => 0
    );
    print {$fh} $content
      or die_tool("Cannot write $path: $!");
    close $fh
      or die_tool("Cannot close $path: $!");
    return $path;
}

sub trim {
    my ($v) = @_;
    $v = "" unless defined $v;
    $v =~ s/^\s+//;
    $v =~ s/\s+$//;
    return $v;
}

sub should_skip_link {
    my ($link) = @_;
    return 1 if !defined $link || $link eq "";
    return 1
      if $link =~ /^\s*(?:mailto|tel|javascript|data):/i;
    return 1
      if $link =~ /^\s*[A-Za-z][A-Za-z0-9+.-]*:/
      && $link !~ /^\s*(?:https?|file):/i;
    return 1 if $link =~ m{^(?:https?:)?//[^/?#]+\.(?:onion|i2p)(?::\d+)?(?:[/?#]|$)}i;
    return 0;
}

sub is_external_link {
    my ($link) = @_;
    return 1 if $link =~ m{^\s*https?://}i;
    return 1 if $link =~ m{^\s*//[^/]};       # proto-rel
    return 0;
}

sub strip_query_fragment {
    my ($link) = @_;
    $link =~ s/[?#].*$// if defined $link;
    return $link;
}

sub url_percent_decode {
    my ($v) = @_;
    # read_all returns bytes. Decode the fragment to the same UTF-8 bytes.
    $v =~ s/%([0-9a-f]{2})/chr hex $1/gei;
    return $v;
}

# Match the site's quoted markup. Consume comments and whole script/style
# elements together so an example in prose or script data is never edited.
my $markup_chunk = qr{
    <!--.*?-->
  | <(?:script|style)\b[^>]*>.*?</(?:script|style)\s*>
  | <[a-z][\w:.-]*\b[^>]*>
}isx;

sub extract_links_from_content {
    my ( $content, $file ) = @_;
    my @found;
    $content =~ s/<!--.*?-->//gs;
    if ( $file =~ /[.](?:html?|xml|svg)\z/i ) {
        while ( $content =~ /($markup_chunk)/g ) {
            my $tag = $1;
            $tag =~ s/>.*/>/s;
            while ( $tag =~ /(?:\s|xlink:)(?:href|src|action)\s*=\s*(['"])(.*?)\1/igs ) {
                push @found, trim($2);
            }
            if ( $tag =~ /\ssrcset\s*=\s*(['"])(.*?)\1/is ) {
                # A comma inside a URL (including a data URI) is not a
                # separator. Only strip trailing commas or skip descriptors.
                my $candidates = $2;
                while ( $candidates =~ /\G[\s,]*(\S+)/g ) {
                    my $url = $1;
                    my $ended = $url =~ s/,+\z//;
                    push @found, $url;
                    $candidates =~ /\G[^,]*/g unless $ended;
                }
            }
            if ( $tag =~ m{^<meta\s+property="og:(?:url|image)"\s+content=\s*"([^"]+)"}i ) {
                push @found, $1;
            }
        }
    }

    # url(...) is a CSS construct. Scanning it in other file types
    # produces false positives such as JavaScript's `new URL(...)`.
    if ( $file =~ /[.](?:css|svg)\z/i ) {
        $content =~ s{/\*.*?\*/}{}gs;
        while ( $content =~ /\burl\(\s*(['"]?)([^'")]+)\1\s*\)/ig ) {
            push @found, trim($2);
        }
    }

    if ( $file =~ /[.]xml\z/i ) {
        # RSS, sitemap and Media RSS destinations are not all hrefs.
        while ( $content =~ m{<(?:link|loc)>\s*([^<]+?)\s*</(?:link|loc)>}g ) {
            push @found, $1;
        }
        while ( $content =~ m{<media:thumbnail\b[^>]*\surl="([^"]+)"}g ) {
            push @found, $1;
        }
    }
    my %seen;
    return grep { !should_skip_link($_) && !$seen{$_}++ } @found;
}

sub internal_candidates {
    my ($link) = @_;
    my @candidates = ($link);

    my $base = $link;
    my $frag = "";
    if ( $base =~ s/(#[^#]*)$// ) {
        $frag = $1;
    }
    my $query = "";
    if ( $base =~ s/(\?[^?]*)$// ) {
        $query = $1;
    }

    my @path_variants = ($base);
    if ( $base !~ m{/$} ) {
        push @path_variants, "${base}.html"
          if $base !~ /\.html?$/i;
        push @path_variants, "${base}/index.html"
          if $base ne "";
    }
    else {
        push @path_variants, "${base}index.html";
    }

    my %seen;
    for my $p (@path_variants) {
        my $cand = "${p}${query}${frag}";
        next if $seen{$cand}++;
        push @candidates, $cand;
    }

    my @uniq;
    %seen = ();
    for my $c (@candidates) {
        next if !defined($c) || $c eq "";
        next if $seen{$c}++;
        push @uniq, $c;
    }
    return @uniq;
}

sub is_within_root {
    my ($path) = @_;
    return 0 if !defined $path;
    return 1 if $path eq $root_dir;
    my $prefix = $root_dir;
    $prefix =~ s{/$}{};
    return index( $path, "$prefix/" ) == 0;
}

my %fragment_cache;
sub resolve_fragment {
    my ( $path, $href ) = @_;
    return ( 1, $path, 'ok' )
      unless $path =~ /[.](?:html?|svg)\z/i && $href =~ /#(.+)\z/;
    my $id = url_percent_decode($1);
    $id =~ s/:~:text=.*\z//;
    return ( 1, $path, 'top' ) if !length $id || lc $id eq 'top';
    if ( !exists $fragment_cache{$path} ) {
        my $markup = read_all($path);
        return ( 0, $path, 'unreadable' ) unless defined $markup;
        $markup =~ s/<!--.*?-->//gs;
        my %ids;
        while ( $markup =~ m{<[a-z][^>]*?\sid\s*=\s*(["'])(.*?)\1}gis ) {
            ++$ids{$2};
        }
        while ( $markup =~ m{<a\b[^>]*?\sname\s*=\s*(["'])(.*?)\1}gis ) {
            $ids{$2} //= 1;
        }
        $fragment_cache{$path} = \%ids;
    }
    my $count = $fragment_cache{$path}{$id} // 0;
    return ( 0, $path, 'missing fragment' ) unless $count;
    return ( 0, $path, 'duplicate fragment' ) if $count > 1;
    return ( 1, $path, 'ok' );
}

sub resolve_internal_link {
    my ( $source_file, $raw_link ) = @_;
    my $target = strip_query_fragment($raw_link);
    $target = url_percent_decode( trim($target) );
    return ( 0, $source_file, 'invalid path' ) if $target =~ /\0/;
    if ( $target eq "" ) {
        return resolve_fragment( $source_file, $raw_link );
    }

    $target =~ s{^file://}{};
    my $absolute;
    if ( $target =~ m{^/} ) {
        my $rel = $target;
        $rel =~ s{^/+}{};
        $absolute = File::Spec->catfile( $root_dir, split m{/+}, $rel );
    }
    else {
        my $src_dir = dirname($source_file);
        $absolute = File::Spec->catfile( $src_dir, split m{/+}, $target );
    }

    my $canon = abs_path($absolute);
    if (   $target !~ m{/\z}
        && defined($canon)
        && is_within_root($canon)
        && -f $canon )
    {
        return resolve_fragment( $canon, $raw_link );
    }

    # Support links to directories by checking index.html
    my $with_index  = File::Spec->catfile( $absolute, "index.html" );
    my $canon_index = abs_path($with_index);
    if (   defined($canon_index)
        && is_within_root($canon_index)
        && -f $canon_index )
    {
        return resolve_fragment( $canon_index, $raw_link );
    }

    return ( 0, $absolute, "missing" );
}

my %external_status_cache;

sub check_external_link {
    my ($url) = @_;
    # Fragments are local to the reader. A shared document needs one GET,
    # even when the articles cite several different sections of it.
    $url =~ s/#.*\z//;
    $url =~ s{^//}{https://};
    $url =~ s/&amp;/&/gi;
    return $external_status_cache{$url} if exists $external_status_cache{$url};

    # SiteLinks checks and pins every hop before invoking curl. Keep its
    # transport policy separate from the editorial check for a usable page.
    my $rc = 0;
    my $capture = sub {
        require_cmd( 'curl', 'external references (--check-links-external)' );
        my $out;
        ( $rc, $out ) = run_capture(@_);
        return ( $rc, $out );
    };
    my $result = SiteLinks::check( $url, $capture );
    my ( $code, $effective ) = @{$result}{qw(code effective)};
    my $status = 'unverified';
    if ( $code =~ /\A2[0-9]{2}\z/ ) {
        $status = $effective eq $url ? 'ok' : 'redirect';
    }
    elsif ( $code eq '404' || $code eq '410' ) {
        $status = 'broken';
    }
    elsif ( $code =~ /\A(?:401|403|405|418|429)\z/ ) {
        $status = 'restricted';
    }
    elsif ( $code =~ /\A(?:408|5[0-9]{2})\z/ ) {
        $status = 'temporary';
    }
    my $detail = $result->{blocked} ? 'blocked by link policy' : "http=$code";
    $detail .= " curl=$rc" if $rc;
    $detail .= ' final=' . strip_query_fragment($effective) if $effective ne $url;
    if ( $status eq 'redirect' && SiteLinks::automatic_edit( $url, $effective ) ) {
        $detail .= ' (HTTPS upgrade or trailing slash)';
    }
    $external_status_cache{$url} = { status => $status, detail => $detail };
    return $external_status_cache{$url};
}

# -------------------------
# Collect files
# -------------------------
my ( @html, @xml, @svg, @css, @js, @json );

my %skip_dir =
  map { $_ => 1 } qw(.git node_modules dist build .cache);

File::Find::find(
    {
        no_chdir => 1,
        wanted   => sub {
            my $path = $File::Find::name;

            if ( -d $path ) {
                my $base = basename($path);
                my $cache = File::Spec->catdir( $root_dir, 'tmp', '.htmltest' );
                if ( $path ne $root_dir && ( $skip_dir{$base} || $path eq $cache ) ) {
                    $File::Find::prune = 1;
                }
                return;
            }
            return unless -f $path;

            my $lc = lc($path);
            if ( $lc =~ /\.html?$/ ) {
                push @html, $path;
                return;
            }
            if ( $lc =~ /\.xml$/ ) {
                push @xml, $path;
                return;
            }
            if ( $lc =~ /\.svg$/ ) {
                push @svg, $path;
                return;
            }
            if ( $lc =~ /\.css$/ ) {
                push @css, $path;
                return;
            }
            if ( $lc =~ /\.(js|mjs|cjs)$/ ) {
                push @js, $path;
                return;
            }
            if ( $lc =~ /\.json$/ ) {
                push @json, $path;
                return;
            }
        },
    },
    $root_dir
);

my $total = @html + @xml + @svg + @css + @js + @json;
if ( $total == 0 ) {
    logi( "No HTML/XML/SVG/CSS/JS/JSON files found" . " under: $root_dir" );
    exit 0;
}

logi(   "Found $total files (HTML="
      . scalar(@html)
      . ", XML="
      . scalar(@xml)
      . ", SVG="
      . scalar(@svg)
      . ", CSS="
      . scalar(@css) . ", JS="
      . scalar(@js)
      . ", JSON="
      . scalar(@json)
      . ")" );

# -------------------------
# Tools (compiled binaries)
# -------------------------
my $tidy    = "tidy";
my $xmllint = "xmllint";
my $dprint  = "dprint";

require_cmd( $tidy,    "HTML formatting/validation" )    if @html;
require_cmd( $xmllint, "XML/SVG formatting/validation" ) if ( @xml || @svg );
require_cmd( $dprint,  "CSS/JS/JSON formatting/validation" )
  if ( ( @css || @js || @json ) && !$is_openbsd );
require_cmd( 'jq',   "JSON formatting/validation (jq)" ) if @json;
require_cmd( 'hunspell', "spell checking (--check-spelling)" )
  if $check_spelling;

local $ENV{XMLLINT_INDENT} = "  ";

# -------------------------
# Use the repository's pinned plugins. A validation run must not update
# its own formatter or silently succeed after failing to load a plugin.
# -------------------------
my @tmp_paths;
my $dprint_cfg = File::Spec->catfile( $root_dir, 'dprint.json' );
if ( !$is_openbsd && ( @css || @js || @json ) && !-f $dprint_cfg ) {
    $dprint_cfg = File::Spec->catfile( $default_root, 'dprint.json' );
    die_tool("Missing dprint.json") unless -f $dprint_cfg;
}

END { unlink $_ for @tmp_paths; }

# -------------------------
# Tracking
# -------------------------
my %format_needed;               # file => 1 (--check only)
my %validate_failed;             # file => 1
my %link_replacements;           # file => { old_link => new_link }
my $link_report_file     = "";
my $spelling_report_file = "";
my $extra_failed         = 0;    # --check-all sub-checks (prove/linters)

sub mark_format_needed {
    my ($file) = @_;
    $format_needed{$file} = 1
      if defined $file && length $file;
}

sub mark_validate_failed {
    my ($file) = @_;
    $validate_failed{$file} = 1
      if defined $file && length $file;
}

sub register_link_replacement {
    my ( $file, $old, $new ) = @_;
    return
         if !defined($file)
      || !defined($old)
      || !defined($new);
    return if $old eq "" || $new eq "" || $old eq $new;
    return if is_external_link($old) || is_external_link($new);
    $link_replacements{$file} ||= {};
    $link_replacements{$file}{$old} = $new;
}

sub replace_in_tag {
    my ( $chunk, $old, $new, $count ) = @_;
    return $chunk if $chunk =~ /^<!--/;
    my ( $tag, $body ) = $chunk =~ /\A([^>]*>)(.*)\z/s;
    ${$count} += $tag =~
      s{((?:\s|xlink:)(?i:href|src|action)\s*=\s*(["']))\Q$old\E\2}{$1$new$2}g;
    return $tag . $body;
}

sub apply_link_replacements {
    return if !%link_replacements;
    return if !$mode_apply;

    my @files = sort keys %link_replacements;
    for my $file (@files) {
        my $content = read_all($file);
        if ( !defined $content ) {
            loge( "Could not read file to apply" . " link fixes: $file" );
            mark_validate_failed($file);
            next;
        }

        my @pairs =
          sort { length( $b->[0] ) <=> length( $a->[0] ) }
          map  { [ $_, $link_replacements{$file}{$_} ] }
          keys %{ $link_replacements{$file} };

        my $changed = 0;
        for my $pair (@pairs) {
            my ( $old, $new ) = @{$pair};
            my $count = 0;
            if ( $file =~ /[.](?:html?|svg)\z/i ) {
                $content =~ s{($markup_chunk)}{replace_in_tag($1, $old, $new, \$count)}ge;
            }
            if ( $file =~ /[.](?:css|svg)\z/i ) {
                $count += $content =~
                  s{(?:/\*.*?\*/|<!--.*?-->)(*SKIP)(*FAIL)|(\b(?i:url)\(\s*(["']?))\Q$old\E(\2\s*\))}{$1$new$3}gs;
            }
            $changed += $count;
        }

        # A link can appear in both an editable attribute and metadata or
        # srcset. Report any reference that still requires a manual edit.
        for my $link ( extract_links_from_content( $content, $file ) ) {
            next unless exists $link_replacements{$file}{$link};
            loge("Unresolved link after attempted correction: $link in $file");
            mark_validate_failed($file);
        }

        if ($changed) {
            write_all( $file, $content ) or do {
                loge( "Failed to write link fixes" . " to file: $file" );
                mark_validate_failed($file);
                next;
            };
            logi( "Applied $changed link fix(es)" . " in: $file" );
        }
    }
}

sub check_search_templates {
    my ( $file, $content ) = @_;
    # Browser URL templates are not clickable URLs. Requesting the
    # suggestions path without a query can return a misleading HTTP 400.
    $content =~ s/<!--.*?-->//gs;
    my @tags = $content =~ m{(<Url\b[^>]*>)}g;
    my $search = 0;
    for my $tag (@tags) {
        my ($template) = $tag =~ /\stemplate="([^"]+)"/;
        if ( !defined $template
            || $template !~ m{\Ahttps://noai[.]duckduckgo[.]com/}
            || $template !~ /(?:[?]|&amp;)q=\{searchTerms\}(?:&amp;|\z)/ )
        {
            loge("Unexpected OpenSearch host or missing query in $file");
            mark_validate_failed($file);
        }
        $search++ if $tag =~ m{\stype="text/html"};
    }
    if ( !$search ) {
        loge("Missing HTML search template in $file");
        mark_validate_failed($file);
    }
}

sub run_link_checks {
    my @scan_files = ( @html, @xml, @svg, @css );
    return if !@scan_files;

    logi( $external_links
        ? "Checking internal links and external HTTP destinations..."
        : "Checking internal links against the local files..." );

    my @local_rows;
    my @external_rows;

    for my $file (@scan_files) {
        my $content = read_all($file);
        if ( !defined $content ) {
            loge( "Could not read file for link" . " check: $file" );
            mark_validate_failed($file);
            next;
        }

        check_search_templates( $file, $content )
          if $file eq File::Spec->catfile( $root_dir, 'ddgnoai', 'opensearch.xml' );
        my @links = extract_links_from_content( $content, $file );
        for my $link (@links) {
            my $target = $link;
            # Canonical, hreflang, RSS, Open Graph and sitemap URLs must
            # already resolve in the source tree, even before publication.
            my $local_url = $target =~ s{\A(?:https?:)?//uhden[.]dev(?=[/?#]|\z)}{}i;
            $target = "/$target" if $local_url && $target !~ m{^/};

            if ( !$local_url && is_external_link($target) ) {
                next if !$external_links;
                my $result = check_external_link($target);
                my $status = $result->{status};
                push @external_rows, {
                    file   => $file,
                    link   => $link,
                    status => $status,
                    detail => $result->{detail},
                };
                # A redirect may point at a login page or a different work.
                # Never replace a citation based only on an HTTP response.
                if ( $status ne 'ok' && $status ne 'redirect' ) {
                    my $shown = strip_query_fragment($target);
                    logw("$status reference $shown in $file ($result->{detail})");
                    mark_validate_failed($file);
                }
                next;
            }

            my ( $ok, $resolved, $why ) = resolve_internal_link( $file, $target );
            my $row = {
                file   => $file,
                link   => $link,
                status => ( $ok ? "ok" : "broken" ),
                detail => $resolved,
                reason => $ok ? '' : $why,
            };

            if ( !$ok ) {
                my $applied = 0;
                # XML is generated. A missing fragment requires an author's
                # decision, never an extension guessed from the target path.
                if ( $why eq 'missing' && !$local_url && $file !~ /[.]xml\z/i ) {
                    for my $candidate ( internal_candidates($link) ) {
                        my ($found) = resolve_internal_link( $file, $candidate );
                        next unless $found;
                        $row->{proposed} = $candidate;
                        $row->{reason} = 'internal-candidate';
                        if ($mode_apply) {
                            register_link_replacement( $file, $link, $candidate );
                            $applied = 1;
                        }
                        last;
                    }
                }
                mark_validate_failed($file) unless $applied;
            }
            push @local_rows, $row;
        }
    }

    apply_link_replacements();

    my $report = "";
    $report .= "validate-website.pl" . " --check-links report\n";
    $report .= "Root: $root_dir\n";
    $report .= "Mode: " . ( $mode_apply ? "apply" : "check" ) . "\n\n";

    $report .= "=== LOCAL LINKS ===\n";
    if (@local_rows) {
        for my $r (@local_rows) {
            $report .= join( " | ",
                $r->{status}, $r->{file}, $r->{link},
                ( $r->{detail}   // "" ),
                ( $r->{proposed} // "" ),
                ( $r->{reason}   // "" ) ) . "\n";
        }
    }
    else {
        $report .= "(none)\n";
    }

    $report .= "\n=== EXTERNAL LINKS ===\n";
    if (@external_rows) {
        for my $r (@external_rows) {
            $report .= join( " | ",
                $r->{status}, $r->{file}, $r->{link},
                ( $r->{detail}   // "" ),
                ( $r->{proposed} // "" ),
                ( $r->{reason}   // "" ) ) . "\n";
        }
    }
    else {
        $report .= "(none)\n";
    }

    $link_report_file = make_tmp_file_in_tmp( ".links-report.txt", $report );
    logi( "Temporary link report written to:" . " $link_report_file" );
}

# -------------------------
# Spelling checks
# -------------------------
sub spelling_dictionary_for_html {
    my ( $file, $content ) = @_;

    my $lang = "";
    if ( $content =~ /<html\b[^>]*\blang\s*=\s*(['"])([^'"]+)\1/is ) {
        $lang = lc($2);
        $lang =~ tr/_/-/;
    }

    if ( $lang =~ /^([a-z]{2,3})(?:-|$)/ ) {
        return $spelling_dictionary{$1}
          if exists $spelling_dictionary{$1};
    }

    if ( $lang eq "" ) {
        logw("No HTML lang attribute in $file; using en_US for spelling.");
        return "en_US";
    }

    loge("Unsupported HTML language '$lang' for spelling: $file");
    mark_validate_failed($file);
    return;
}

sub visible_html_text {
    my ($content) = @_;

    # Omit non-editorial and technical blocks. The remaining tags are
    # replaced with spaces so adjacent words cannot be joined.
    $content =~ s/<!--.*?-->/ /gs;
    $content =~
      s{<(script|style|pre|code|kbd|samp|var|svg)\b[^>]*>.*?</\1\s*>}{ }gis;
    $content =~ s/<[^>]*>/ /gs;

    # Decode the entities that affect word boundaries and contractions.
    $content =~ s/(?:&#0*39;|&#x0*27;|&apos;)/'/gi;
    $content =~ s/(?:&#0*34;|&#x0*22;|&quot;)/"/gi;
    $content =~ s/(?:&#0*160;|&#x0*a0;|&nbsp;)/ /gi;
    $content =~ s/&amp;/&/gi;
    $content =~ s/&lt;/</gi;
    $content =~ s/&gt;/>/gi;
    $content =~ s/&[A-Za-z][A-Za-z0-9]+;/ /g;

    # Visible literal URLs and addresses are not natural-language words.
    $content =~ s{\b(?:https?|ftp)://\S+}{ }gi;
    $content =~ s{\b[A-Z0-9._%+-]+\@[A-Z0-9.-]+\.[A-Z]{2,}\b}{ }gi;
    $content =~ s/[ \t]+/ /g;

    return $content;
}

sub spelling_terms {
    my ($dictionary) = @_;
    my $path = File::Spec->catfile( $root_dir, 'docs', 'spelling', $dictionary );
    return unless -f $path;
    my $words = read_all($path);
    defined $words or die_tool("Cannot read spelling vocabulary $path");

    # Match the entire, case-sensitive term before Hunspell splits model
    # names, abbreviations and foreign names (e.g. I2P or Wi-Fi) into
    # unrelated fragments. Text and vocabulary are both raw UTF-8 bytes.
    my @terms = grep { /\S/ && !/^#/ } split /\r?\n/, $words;
    return if !@terms;
    my $pattern = join '|',
      map { join '\s+', map { quotemeta } split / / }
      sort { length($b) <=> length($a) } @terms;
    return qr/(?<![\w\x80-\xff])(?:$pattern)(?![\w\x80-\xff])/;
}

sub hunspell_dictionary_available {
    my ($dictionary) = @_;
    my $probe = make_tmp_file_in_tmp( ".spell-probe.txt", "" );
    push @tmp_paths, $probe;

    my ( $rc, $out, $err ) =
      run_capture( 'hunspell', '-d', $dictionary, '-l', '-i', 'UTF-8', $probe );
    return 1 if $rc == 0;

    loge("Hunspell dictionary '$dictionary' is not available.");
    print {*STDERR} $err if defined($err) && $err ne "";
    return 0;
}

sub run_spelling_checks {
    return if !@html;

    logi("Checking spelling in visible HTML text...");

    my ( %dictionary_ok, %terms );
    my @report_rows;

    for my $file (@html) {
        my $content = read_all($file);
        if ( !defined $content ) {
            loge("Could not read file for spelling check: $file");
            mark_validate_failed($file);
            next;
        }

        my $dictionary = spelling_dictionary_for_html( $file, $content );
        next if !defined $dictionary;

        if ( !exists $dictionary_ok{$dictionary} ) {
            $dictionary_ok{$dictionary} =
              hunspell_dictionary_available($dictionary);
            $terms{$dictionary} = spelling_terms($dictionary);
        }
        if ( !$dictionary_ok{$dictionary} ) {
            mark_validate_failed($file);
            push @report_rows,
              "$file | $dictionary | ERROR: dictionary unavailable";
            next;
        }

        my $text = visible_html_text($content);
        $text =~ s/$terms{$dictionary}/ /g if defined $terms{$dictionary};
        my $input = make_tmp_file_in_tmp( ".spell-input.txt", $text );
        push @tmp_paths, $input;

        my @cmd = ( 'hunspell', '-d', $dictionary, '-l', '-i', 'UTF-8' );
        my $personal =
          File::Spec->catfile( $root_dir, '.hunspell', $dictionary );
        push @cmd, ( '-p', $personal ) if -f $personal;
        push @cmd, $input;

        my ( $rc, $out, $err ) = run_capture(@cmd);
        if ( $rc != 0 ) {
            loge("Hunspell failed (exit $rc): $file");
            print {*STDERR} $err if defined($err) && $err ne "";
            mark_validate_failed($file);
            push @report_rows, "$file | $dictionary | ERROR: hunspell failed";
            next;
        }

        my %unknown;
        for my $word ( split /\R/, ( $out // "" ) ) {
            $word =~ s/^\s+//;
            $word =~ s/\s+$//;
            next if $word eq "";
            $unknown{$word} = 1;
        }

        if (%unknown) {
            mark_validate_failed($file);
            my @words = sort { lc($a) cmp lc($b) || $a cmp $b }
              keys %unknown;
            push @report_rows, "$file | $dictionary | " . join( ", ", @words );
        }
    }

    my $report = "validate-website.pl --check-spelling report\n";
    $report .= "Root: $root_dir\n";
    $report .= "Mode: read-only\n\n";
    if (@report_rows) {
        $report .= join( "\n", @report_rows ) . "\n";
    }
    else {
        $report .= "No spelling problems found.\n";
    }

    $spelling_report_file =
      make_tmp_file_in_tmp( ".spelling-report.txt", $report );
    logi("Temporary spelling report written to: $spelling_report_file");
}

# -------------------------
# tidy options
# -------------------------
my @tidy_common = (
    "-indent", "-quiet",              "-wrap", "80",
    "-utf8",   "--indent-spaces",     "2",     "--tidy-mark",
    "no",      "--preserve-entities", "yes",   "--vertical-space",
    "yes",
);

sub tidy_diagnostics_allowed {
    my ( $rc, $stderr ) = @_;
    return 0 unless $rc == 1;
    return 0 if !defined $stderr || $stderr !~ /\S/;

    # tidy 5.8 predates aria-current and reports it as a proprietary
    # attribute. Accept that single known diagnostic; every other
    # warning or error still fails validation.
    for my $line ( split /\R/, $stderr ) {
        next if $line !~ /\S/;
        next if $line =~ /proprietary attribute "aria-current"/;
        return 0;
    }
    return 1;
}

sub tidy_validate_one {
    my ($file) = @_;

    # Non-zero means warnings/errors.
    # Treat as validation failure unless the only diagnostic is the
    # known tidy 5.8 aria-current false positive.
    my ( $rc, $out, $err ) =
      run_capture( $tidy, @tidy_common, "-errors", $file );
    if ( $rc != 0 && !tidy_diagnostics_allowed( $rc, $err ) ) {
        loge( "tidy validation failed" . " (exit $rc): $file" );
        mark_validate_failed($file);
    }
}

sub tidy_format_or_check_one {
    my ($file) = @_;

    if ($mode_apply) {

        # Format in place
        my @cmd = ( $tidy, @tidy_common, "-m", $file );
        print "[cmd] @cmd\n" if $verbose;
        my ( $rc, undef, $err ) = run_capture(@cmd);
        if ( $rc != 0 && !tidy_diagnostics_allowed( $rc, $err ) ) {

            # Even in apply, a non-zero indicates
            # issues (warnings/errors)
            loge( "tidy formatting reported" . " issues (exit $rc): $file" );
            mark_validate_failed($file);
        }
        return;
    }

    # --check: compare formatted output with file contents
    my ( $rc, $out, $err ) = run_capture( $tidy, @tidy_common, $file );

    if ( $rc != 0 && !tidy_diagnostics_allowed( $rc, $err ) ) {
        loge( "tidy formatting/parse reported" . " issues (exit $rc): $file" );
        mark_validate_failed($file);

        # Still attempt to mark formatting difference
        # if we got output (but don't trust empty output).
    }

    my $before = read_all($file);
    if (   defined($before)
        && defined($out)
        && $out ne ""
        && $out ne $before )
    {
        mark_format_needed($file);
    }
}

sub xmllint_validate_one {
    my ( $file, $label ) = @_;
    my $ok = run_cmd( $xmllint, "--noout", "--nonet", $file );
    if ( !$ok ) {
        loge( "$label validation failed" . " (xmllint): $file" );
        mark_validate_failed($file);
    }
}

sub xmllint_format_or_check_one {
    my ( $file, $label ) = @_;

    my $before = read_all($file);
    if ( !defined $before ) {
        loge("Could not read $label file: $file");
        mark_validate_failed($file);
        return;
    }

    my ( $rc, $out, $err ) =
      run_capture( $xmllint, "--nonet", "--format", $file );
    if ( $rc != 0 || !defined($out) || $out eq "" ) {
        loge( "$label formatting failed" . " (xmllint): $file" );
        mark_validate_failed($file);
        return;
    }

    if ($mode_apply) {
        if ( $out ne $before ) {
            write_all( $file, $out ) or do {
                loge( "Failed to write formatted" . " $label file: $file" );
                mark_validate_failed($file);
            };
        }
    }
    else {
        if ( $out ne $before ) {
            mark_format_needed($file);
        }
    }
}

sub dprint_validate_and_check_or_apply {
    my ($files_ref) = @_;
    return unless @{$files_ref};

    if ($mode_apply) {
        logi("Formatting CSS/JS/JSON with dprint...");
        for my $chunk ( chunked( $files_ref, 120 ) ) {

            # Use run_cmd so dprint writes files
            # in-place and inherits stdout/stderr
            my @cmd = ( $dprint, "fmt", "--config", $dprint_cfg, @{$chunk} );
            print "[cmd] @cmd\n" if $verbose;
            my $ok = run_cmd(@cmd);

            # run_cmd returns true on success
            if ( !$ok ) {
                loge(   "dprint formatting/parse"
                      . " failed for some files"
                      . " in chunk." );
                mark_validate_failed($_)
                  for @{$chunk};
            }
        }
        return;
    }

    logi("Checking CSS/JS/JSON formatting and validity with dprint...");
    for my $chunk ( chunked( $files_ref, 120 ) ) {

        my ( $rc, $out, $err ) =
          run_capture( $dprint, "check", "--config", $dprint_cfg,
            "--list-different", @{$chunk} );

        if ( $rc == 0 ) {
            next;    # formatted + parsed OK
        }

        # When not formatted, dprint often lists
        # file paths (stdout).
        my $any_listed = 0;
        for my $line ( split /\n/, ( $out // "" ) ) {
            $line =~ s/\r$//;
            next unless length $line;
            $any_listed = 1;
            mark_format_needed($line);
        }

        # If no list, conservatively mark the chunk
        # as either "format needed" or
        # "validation failed".
        if ( !$any_listed ) {
            mark_format_needed($_) for @{$chunk};
        }

        # If stderr has content, treat as validation
        # failure (parse/plugin/config errors).
        if ( defined($err) && $err =~ /\S/ ) {
            loge(   "dprint reported errors while"
                  . " checking (see stderr with"
                  . " --verbose)." );
            mark_validate_failed($_) for @{$chunk};
            print {*STDERR} $err if $verbose;
        }
    }
}

sub run_validations {
    if (@html) {
        logi(
            (
                $mode_apply
                ? "Formatting"
                : "Checking formatting of"
            )
            . " HTML with tidy..."
        );
        tidy_format_or_check_one($_) for @html;

        logi( "Validating HTML with tidy" . " (as supported)..." );
        tidy_validate_one($_) for @html;
    }

    if (@xml) {
        logi(
            (
                $mode_apply
                ? "Formatting"
                : "Checking formatting of"
            )
            . " XML with xmllint..."
        );
        xmllint_format_or_check_one( $_, "XML" )
          for @xml;

        logi( "Validating XML well-formedness" . " with xmllint..." );
        xmllint_validate_one( $_, "XML" ) for @xml;
    }

    if (@svg) {
        logi(
            (
                $mode_apply
                ? "Formatting"
                : "Checking formatting of"
            )
            . " SVG with xmllint..."
        );
        xmllint_format_or_check_one( $_, "SVG" )
          for @svg;

        logi( "Validating SVG well-formedness" . " with xmllint..." );
        xmllint_validate_one( $_, "SVG" ) for @svg;
    }

    if ( @css || @js || @json ) {
        if ($is_openbsd) {
            logw(
                "OpenBSD: skipping dprint for" . " CSS/JS/JSON (not ported)" );
        }
        else {
            my @pfiles = ( @css, @js, @json );
            dprint_validate_and_check_or_apply( \@pfiles );
        }
    }

    if (@json) {
        logi(
            (
                $mode_apply
                ? "Formatting"
                : "Checking formatting of"
            )
            . " JSON with jq..."
        );
        for my $f (@json) {
            my $before = read_all($f);
            if ( !defined $before ) {
                loge("Could not read JSON file: $f");
                mark_validate_failed($f);
                next;
            }

            my ( $rc, $out, $err ) = run_capture( 'jq', '.', $f );
            if ( $rc != 0 ) {
                loge( "jq validation/parse failed" . " (exit $rc): $f" );
                mark_validate_failed($f);
                print {*STDERR} $err if $verbose;
                next;
            }

            if ($mode_apply) {
                if ( $out ne $before ) {
                    write_all( $f, $out ) or do {
                        loge(   "Failed to write"
                              . " formatted JSON"
                              . " file: $f" );
                        mark_validate_failed($f);
                    };
                }
            }
            else {
                if ( $out ne $before ) {
                    mark_format_needed($f);
                }
            }
        }
    }
}

sub summarize_and_exit {
    my @fmt = sort keys %format_needed;
    my @bad = sort keys %validate_failed;

    if ( !$mode_apply && @fmt ) {
        loge(   "Formatting is not clean (--check): "
              . scalar(@fmt)
              . " file(s) would change." );
        for my $i ( 0 .. $#fmt ) {
            last if $i > 199;
            print {*STDERR} "  - $fmt[$i]\n";
        }
    }

    if (@bad) {
        loge( "Validation failed: " . scalar(@bad) . " file(s)." );
        for my $i ( 0 .. $#bad ) {
            last if $i > 199;
            print {*STDERR} "  - $bad[$i]\n";
        }
    }

    if ( ( !$mode_apply && @fmt ) || @bad || $extra_failed ) {
        exit 2;
    }

    logi(
        $mode_apply
        ? "Done. Formatting applied and" . " validation passed."
        : "Done. Formatting clean and" . " validation passed."
    );
    if ( $check_links && $link_report_file ne "" ) {
        logi("Link report: $link_report_file");
    }
    if ( $check_spelling && $spelling_report_file ne "" ) {
        logi("Spelling report: $spelling_report_file");
    }

    exit 0;
}

# -------------------------
# --check-all extras: regression tests and optional linters
# -------------------------
sub run_optional {
    my ( $label, $tool, @args ) = @_;
    if ( !have_cmd($tool) ) {
        logw("Optional tool '$tool' for $label not found; skipped.");
        return 1;
    }
    logi("Running $label ($tool)...");

    # Run from the repository root so tools with cwd-relative
    # configuration (htmltest, lychee) behave consistently.
    my $old = Cwd::getcwd();
    chdir $root_dir or do {
        loge("Could not enter $root_dir: $!");
        $extra_failed = 1;
        return 0;
    };
    my $ok = run_cmd( $tool, @args );
    chdir $old or warn "Could not return to $old: $!\n";

    if ( !$ok ) {
        loge("$label failed ($tool).");
        $extra_failed = 1;
    }
    return $ok;
}

sub run_tests {
    my $tdir = File::Spec->catdir( $root_dir, 't' );
    if ( !-d $tdir ) {
        logw("No t/ directory; skipping regression tests.");
        return 1;
    }
    if ( !have_cmd('prove') ) {
        logw("prove not found; skipping regression tests.");
        return 1;
    }
    logi("Running regression tests (prove)...");
    my $ok = run_cmd( 'prove', $tdir );
    if ( !$ok ) {
        loge("Regression tests failed (prove).");
        $extra_failed = 1;
    }
    return $ok;
}

sub run_linters {
    # htmltest and Lychee resolve relative inputs against the working
    # directory. Keep --root authoritative even when called from elsewhere.
    chdir $root_dir or die_tool("Cannot enter $root_dir: $!");
    run_optional( 'HTML validation (Nu)', 'vnu', @html )
      if @html;
    for my $file (@js) {
        run_optional( 'JavaScript syntax', 'node', '--check', $file );
    }

    my $workflow_dir = File::Spec->catdir( $root_dir, '.github', 'workflows' );
    my @workflows = map { bsd_glob( File::Spec->catfile( $workflow_dir, $_ ) ) }
      qw(*.yml *.yaml);
    run_optional( 'Actions workflows', 'actionlint', @workflows ) if @workflows;

    if (@css) {
        my $cfg = File::Spec->catfile( $root_dir, '.stylelintrc.json' );
        if ( -f $cfg ) {
            run_optional( 'CSS lint', 'stylelint', @css, '--config', $cfg );
        }
        else {
            logw("No .stylelintrc.json; skipping stylelint.");
        }
    }

    my @shell = (
        bsd_glob( File::Spec->catfile( $root_dir, 'scripts', '*.sh' ) ),
        bsd_glob( File::Spec->catfile( $root_dir, '.github', 'scripts', '*.sh' ) ),
    );
    if (@shell) {
        run_optional( 'Shell lint', 'shellcheck', '-s', 'sh', @shell );
        if ( have_cmd('sh') ) {
            for my $f (@shell) {
                run_optional( "Shell syntax " . basename($f), 'sh', '-n', $f );
            }
        }
    }

    if ( -f File::Spec->catfile( $root_dir, '.perlcriticrc' ) ) {
        my @perl = bsd_glob( File::Spec->catfile( $root_dir, 'scripts', '*.pl' ) );
        run_optional( 'Perl lint (Perl::Critic)', 'perlcritic', @perl )
          if @perl;
    }

    my $hcfg = File::Spec->catfile( $root_dir, '.htmltest.yml' );
    run_optional( 'Internal link check', 'htmltest', '-c', $hcfg )
      if -f $hcfg;

    if ( have_cmd('lychee') ) {
        my @excl = (
            '--exclude-path', '.git', '--exclude-path', 'archive',
            '--exclude-path', 'tmp',
        );
        # Lychee only parses RSS, Atom and sitemaps as XML. The link pass
        # checks OpenSearch templates separately and xmllint checks the XML.
        push @excl, qw(--exclude-path ddgnoai/opensearch.xml)
          if -f File::Spec->catfile( $root_dir, 'ddgnoai', 'opensearch.xml' );
        run_optional( 'Offline link check (lychee)',
            'lychee', '--offline', '--no-progress', '--root-dir', $root_dir,
            @excl,    '.' );
    }
    else {
        logw("Optional tool 'lychee' not found; skipped offline link check.");
    }
}

sub main {
    # Finish any link edits before formatting so wrapped lines stay current.
    run_link_checks()     if $check_links;
    run_validations();
    run_tests()           if $check_all;
    run_spelling_checks() if $check_spelling;
    run_linters()         if $check_all;
    summarize_and_exit();
}

main();
