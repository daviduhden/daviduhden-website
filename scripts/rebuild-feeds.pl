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
# REBUILD feed files by scanning the articles directory from
# scratch. Parses article headers/metadata, sorts entries by
# publication date and then regenerates feed content to keep
# output consistent and deterministic.
#
# Usage:
#   rebuild-feeds.pl [--base-url URL | --relative-links]
#
# Behavior:
#   - Detects supported feed files under ../feeds
#   - Reads metadata from ../articles/*.html
#   - Keeps publication and revision dates separate in both languages
#   - Rewrites feed files in UTF-8 with escaped XML content

use strict;
use warnings;
use utf8;

use Cwd            qw(abs_path);
use File::Basename qw(basename dirname);
use File::Find;
use File::Spec;
use File::Temp   qw(tempfile);
use Getopt::Long qw(GetOptions);
use Time::Local  qw(timegm);

my $script_dir   = ( File::Spec->splitpath($0) )[1];
my $root_dir     = File::Spec->catdir( $script_dir, '..' );
my $feeds_dir    = File::Spec->catdir( $root_dir,   'feeds' );
my $articles_dir = File::Spec->catdir( $root_dir,   'articles' );

my $abs_root = abs_path($root_dir);
$root_dir = $abs_root
  if defined $abs_root && length $abs_root;
$feeds_dir    = File::Spec->catdir( $root_dir, 'feeds' );
$articles_dir = File::Spec->catdir( $root_dir, 'articles' );

# External readers need absolute links. The original, opaque GUIDs stay
# independent of the public host or any mirror-specific base URL.
my $canonical = 'https://uhden.dev';
my ( $base_url, $relative );
my $usage = "Usage: $0 [--base-url URL | --relative-links]\n";
GetOptions( 'base-url=s' => \$base_url, 'relative-links' => \$relative )
  or die $usage;
die $usage if @ARGV || ( defined $base_url && $relative );
$base_url //= $canonical;
$base_url =~ s{/+\z}{};
die "Invalid base URL\n" unless $base_url =~ m{
    \Ahttps?://(?:[a-z0-9.-]+|\[[0-9a-f:]+\])(?::[0-9]+)?
    (?:/(?![.]{1,2}(?:/|\z))[a-z0-9._~-]+)*\z
}ix;
$base_url = '' if $relative;

binmode STDOUT, ':encoding(UTF-8)';
binmode STDERR, ':encoding(UTF-8)';

sub die_tool { die "[ERROR] $_[0]\n"; }
sub logi     { print "[INFO] $_[0]\n"; }

sub read_file {
    my ($path) = @_;
    open my $fh, '<:encoding(UTF-8)', $path
      or die_tool("Could not read $path: $!");
    local $/ = undef;
    my $content = <$fh>;
    defined $content
      or die_tool("Could not read $path: $!");
    close $fh
      or die_tool("Could not close $path: $!");
    return $content;
}

sub write_file {
    my ( $path, $content ) = @_;

    # Atomic, same-directory replacement: readers only ever observe the
    # old or the new file, never a partial write.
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
    if ( !binmode( $fh, ':encoding(UTF-8)' ) || !print {$fh} $content ) {
        my $err = $!;
        close $fh or warn "Could not close $tmp: $!\n";
        unlink $tmp;
        die_tool("Could not write $path: $err");
    }
    if ( !close $fh ) {
        my $err = $!;
        unlink $tmp;
        die_tool("Could not close $path: $err");
    }
    if ( defined $mode && !chmod $mode, $tmp ) {
        my $err = $!;
        unlink $tmp;
        die_tool("Could not set permissions on $path: $err");
    }
    if ( !rename $tmp, $path ) {
        my $err = $!;
        unlink $tmp;
        die_tool("Could not replace $path: $err");
    }
    return 1;
}

sub xml_escape {
    my ($text) = @_;
    return '' unless defined $text;
    $text =~ s/[\x00-\x08\x0B\x0C\x0E-\x1F\x{FFFE}\x{FFFF}]/\x{FFFD}/g;
    $text =~ s/&/&amp;/g;
    $text =~ s/</&lt;/g;
    $text =~ s/>/&gt;/g;
    return $text;
}

sub xml_char {
    my ($code) = @_;
    return if !defined $code;
    return chr $code
      if $code == 0x09 || $code == 0x0A || $code == 0x0D;
    return chr $code
      if ( $code >= 0x20 && $code <= 0xD7FF )
      || ( $code >= 0xE000   && $code <= 0xFFFD )
      || ( $code >= 0x10_000 && $code <= 0x10_FFFF );
    return;
}

sub decode_entities {
    my ($text) = @_;
    return '' unless defined $text;

    # Decode the common named entities plus numeric references so that
    # HTML-sourced text can be safely re-encoded as XML without double
    # encoding. Unknown entities are left untouched.
    my %named = (
        amp  => '&',
        lt   => '<',
        gt   => '>',
        quot => '"',
        apos => "'",
        nbsp => "\x{a0}",
    );

    $text =~ s{&(\#[0-9]+|\#[xX][0-9A-Fa-f]+|[A-Za-z][A-Za-z0-9]*);}{
        my $e = $1;
        if ( $e =~ /^\#([0-9]+)$/ ) {
            my $char = xml_char($1);
            defined $char ? $char : "\x{FFFD}";
        }
        elsif ( $e =~ /^\#[xX]([0-9A-Fa-f]+)$/ ) {
            my $char = xml_char( hex $1 );
            defined $char ? $char : "\x{FFFD}";
        }
        elsif ( exists $named{$e} ) {
            $named{$e};
        }
        else {
            "&$e;";
        }
    }ge;

    return $text;
}

sub iso_to_epoch {
    my ($iso) = @_;
    return unless defined $iso;
    if (
        $iso =~ m{^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2}):(\d{2})
  (Z|([+-])(\d{2}):(\d{2}))?$}x
      )
    {
        my ( $Y, $M, $D, $h, $m, $s, undef, $sign, $oh, $om ) =
          ( $1, $2, $3, $4, $5, $6, $7, $8, $9, ${10} );
        return if defined $oh && ( $oh > 23 || $om > 59 );
        my $epoch = timegm( $s, $m, $h, $D, $M - 1, $Y );
        if ( defined $sign && defined $oh ) {
            my $ofs = $oh * 3600 + $om * 60;
            $epoch -= ( $sign eq '+' ) ? $ofs : -$ofs;
        }
        return $epoch;
    }
    if ( $iso =~ /^(\d{4})-(\d{2})-(\d{2})$/ ) {
        return timegm( 0, 0, 0, $3, $2 - 1, $1 );
    }
    return;
}

sub format_pubdate {
    my ($epoch) = @_;
    my @wday_en = qw(Sun Mon Tue Wed Thu Fri Sat);
    my @mon_en  = qw(Jan Feb Mar Apr May Jun Jul
      Aug Sep Oct Nov Dec);

    my ( $sec, $min, $hour, $mday, $mon, $year, $wday ) = gmtime($epoch);
    $year += 1900;
    return sprintf( '%s, %02d %s %d %02d:%02d:%02d GMT',
        $wday_en[$wday], $mday, $mon_en[$mon], $year, $hour, $min, $sec );
}

sub normalize_root_relative {
    my ($href) = @_;
    $href //= '';
    $href =~ s/^\s+|\s+$//g;
    $href =~ s{\A(?:https?:)?//[^/]+}{}i;
    $href =~ s{\A(?:[.]{1,2}/+)*/*}{};
    return "/$href";
}

sub detect_feeds {
    my %out;
    my $blog_en = File::Spec->catfile( $feeds_dir, 'blog.xml' );
    my $blog_es = File::Spec->catfile( $feeds_dir, 'blog-es.xml' );
    my $art_en  = File::Spec->catfile( $feeds_dir, 'articles.xml' );
    my $art_es  = File::Spec->catfile( $feeds_dir, 'articles-es.xml' );

    if ( -f $blog_en ) {
        $out{en} = $blog_en;
        $out{es} = $blog_es if -f $blog_es;
        return \%out;
    }
    if ( -f $art_en ) {
        $out{en} = $art_en;
        $out{es} = $art_es if -f $art_es;
        return \%out;
    }
    die_tool( "No supported feed files found in" . " $feeds_dir" );
}

sub meta_content {
    my ( $html, $name ) = @_;
    # Match each quote pair independently. Apostrophes in a double-quoted
    # description are ordinary text, and content may precede the key.
    my ( undef, undef, $value ) = $html =~ m{
        <meta\b
        (?=[^>]*\s(?:name|property)\s*=\s*(["'])\s*\Q$name\E\s*\1)
        [^>]*\scontent\s*=\s*(["'])(.*?)\2
        [^>]*>
    }isx;
    return $value;
}

sub article_date {
    my ( $path, $field, $iso ) = @_;
    my $epoch = eval { iso_to_epoch($iso) };
    die_tool("Missing or invalid $field in $path") if !defined $epoch;
    return $epoch;
}

sub extract_metadata {
    my ($path) = @_;
    my $html = read_file($path);

    # Prefer the authored article header, but allow older pages without the
    # wrapper to remain feedable by falling back to the whole document.
    my ($article_header) = $html =~ m{<header[^>]*\bid\s*=\s*["']
        article-header["'][^>]*>
        (.*?)</header>}isx;
    my $content_scope =
      defined $article_header
      ? $article_header
      : $html;

    my ($lang) = $html =~ /<html\b[^>]*\slang\s*=\s*["']([^"']+)["']/i;
    $lang =
      defined $lang && $lang =~ /^es/i
      ? 'es'
      : 'en';

    my ($title) = $content_scope =~ /<h1[^>]*>\s*(.*?)\s*<\/h1>/is;
    $title //= 'Untitled';
    $title =~ s/<[^>]+>//g;
    $title =~ s/\s+/ /g;
    $title =~ s/^\s+|\s+$//g;
    $title = decode_entities($title);

    my $desc = meta_content( $html, 'description' ) // '';
    if ( !length $desc ) {
        ($desc) = $content_scope =~ m{<p[^>]*\bclass\s*=\s*["']
           [^"']*\blede\b[^"']*["'][^>]*>
           \s*(.*?)\s*</p>}isx;
        $desc //= '';
    }
    if ( !length $desc ) {
        ($desc) = $content_scope =~ /<p[^>]*>\s*(.*?)\s*<\/p>/is;
        $desc //= '';
    }
    $desc =~ s/<[^>]+>//g;
    $desc =~ s/\s+/ /g;
    $desc =~ s/^\s+|\s+$//g;
    $desc = decode_entities($desc);

    # The edition date is stable. A new checkout or an editorial revision
    # must never move an old post to the top of a subscriber's inbox.
    my ($first_time) = $content_scope =~ /(<time\b[^>]*>)/i;
    my ($iso) = ( $first_time // '' ) =~ /\sdatetime\s*=\s*["']([^"']+)["']/i;
    my $epoch = article_date( $path, 'edition date', $iso );
    my $modified = meta_content( $html, 'article:modified_time' );
    my $updated = defined $modified
      ? article_date( $path, 'article:modified_time', $modified )
      : $epoch;
    die_tool("Revision predates the edition in $path") if $updated < $epoch;

    my $image = meta_content( $html, 'og:image' );
    my $thumbnail = '';
    if ( defined $image ) {
        $image =~ s{^\Q$canonical\E(?=/)}{};
        $image =~ m{\A/images/[a-z0-9_-]+[.](?:png|jpe?g|webp)\z}i
          or die_tool("Expected a local preview image in $path");
        my $url = abs_url($image);
        $thumbnail = qq(      <media:thumbnail url="$url");
        for my $dim (qw(width height)) {
            my $size = meta_content( $html, "og:image:$dim" );
            next unless defined $size;
            $size =~ /\A[1-9][0-9]*\z/ or die_tool("Invalid $dim in $path");
            $thumbnail .= qq( $dim="$size");
        }
        $thumbnail .= "/>\n";
    }

    my $file = File::Spec->abs2rel( $path, $articles_dir );
    $file =~ s{\\}{/}g;
    $file =~ s/\.html$//i;

    return {
        slug  => $file,
        lang  => $lang,
        title => $title,
        desc  => $desc,
        epoch     => $epoch,
        updated   => $updated,
        thumbnail => $thumbnail,
    };
}

sub collect_articles {
    my ($has_es_feed) = @_;
    -d $articles_dir && -r $articles_dir && -x $articles_dir
      or die_tool("Cannot read article directory $articles_dir");
    my @rows;
    find(
        {
            no_chdir => 1,
            wanted   => sub {
                my $path = $File::Find::name;
                return unless -f $path;
                return unless $path =~ /\.html$/i;
                return if $path =~ m{/index[.]html$};

                my $meta = extract_metadata($path);
                if ( !$has_es_feed ) {
                    $meta->{lang} = 'en';
                }
                push @rows, $meta;
            },
        },
        $articles_dir
    );

    @rows =
      sort { $b->{epoch} <=> $a->{epoch} || $a->{slug} cmp $b->{slug} } @rows;
    return \@rows;
}

sub abs_url {
    my ($path) = @_;
    return $path        if !length $base_url;
    return $path        if $path =~ m{^[a-z][a-z0-9+.-]*://}i;
    return "$base_url/" if $path eq '/';
    return $path        if $path !~ m{^/};
    return "$base_url$path";
}

sub render_feed {
    my ( $feed_path, $lang, $rows ) = @_;
    my $xml = read_file($feed_path);
    $xml =~ m{<channel\b[^>]*>.*?</channel>}s
      or die_tool("Missing or incomplete channel in $feed_path");

    # Do not mistake the first item's metadata for missing channel fields.
    my ($channel) = split /<item\b/, $xml, 2;
    my ($channel_title) = $channel =~ m{<title>(.*?)</title>}s;
    $channel_title = xml_escape( decode_entities( $channel_title // 'RSS Feed' ) );
    my ($channel_link) = $channel =~ m{<link>(.*?)</link>}s;
    $channel_link = normalize_root_relative( decode_entities($channel_link) );
    # Only the previous self link identifies the deployment prefix.
    my ($previous_self) = $channel =~ m{
        <atom:link\b (?=[^>]*\srel\s*=\s*["']self["'])
        [^>]*\shref\s*=\s*["']([^"']+)["']
    }ix;
    if ( defined $previous_self ) {
        my $self = normalize_root_relative( decode_entities($previous_self) );
        my ($prefix) = $self =~ m{^(.+)/feeds/[^/]+[.]xml$};
        $channel_link =~ s{^\Q$prefix\E/}{/} if defined $prefix;
    }
    $channel_link = xml_escape( abs_url($channel_link) );
    my ($channel_desc) = $channel =~ m{<description>(.*?)</description>}s;
    $channel_desc = xml_escape( decode_entities($channel_desc) );
    my $feed_name = basename($feed_path);
    my $feed_self = abs_url("/feeds/$feed_name");

    my $items = '';
    my $last_epoch;
    for my $r ( @{$rows} ) {
        next if $r->{lang} ne $lang;
        my $pub     = format_pubdate( $r->{epoch} );
        my $rel_url = xml_escape("/articles/$r->{slug}.html");
        my $link    = abs_url($rel_url);
        my ( $s, $m, $h, $day, $month, $year ) = gmtime( $r->{updated} );
        my $updated = sprintf '%04d-%02d-%02dT%02d:%02d:%02dZ',
          $year + 1900, $month + 1, $day, $h, $m, $s;
        $last_epoch = $r->{updated}
          if !defined $last_epoch || $last_epoch < $r->{updated};
        $items .= join '',
          "    <item>\n",
          "      <title>",
          xml_escape( $r->{title} ),
          "</title>\n",
          "      <link>$link</link>\n",
          "      <description>",
          xml_escape( $r->{desc} ),
          "</description>\n",
          "      <pubDate>$pub</pubDate>\n",
          "      <atom:updated>$updated</atom:updated>\n",
          $r->{thumbnail},
          "      <guid" . " isPermaLink=\"false\">" . "$rel_url" . "</guid>\n",
          "    </item>\n";
    }

    my $last_build;
    if ( defined $last_epoch ) {
        $last_build = format_pubdate($last_epoch);
    }
    else {
        # Keep an empty feed deterministic: retain the existing
        # lastBuildDate instead of stamping it with the current time.
        my ($existing) = $xml =~ m{<lastBuildDate>\s*(.*?)\s*</lastBuildDate>}s;
        $last_build =
          defined $existing && length $existing
          ? $existing
          : format_pubdate(0);
    }

    my $new_xml = join '',
      qq(<?xml version="1.0" encoding="UTF-8"?>\n),
      qq(<rss xmlns:atom="http://www.w3.org/2005/Atom" ),
      qq(xmlns:media="http://search.yahoo.com/mrss/" version="2.0">\n),
      qq(  <channel>\n),
      qq(    <title>$channel_title</title>\n),
      qq(    <link>$channel_link</link>\n),
      qq(    <description>$channel_desc) . qq(</description>\n),
      qq(    <language>$lang</language>\n),
      qq(    <lastBuildDate>$last_build) . qq(</lastBuildDate>\n),
      qq(    <atom:link href="$feed_self")
      . qq( rel="self")
      . qq( type="application/rss+xml"/>\n),
      $items,
      qq(  </channel>\n),
      qq(</rss>\n);

    return $new_xml;
}

sub main {
    my $feeds       = detect_feeds();
    my $has_es_feed = exists $feeds->{es} ? 1 : 0;
    my $rows        = collect_articles($has_es_feed);

    # Read every channel before replacing any of the feeds.
    my @languages = sort keys %{$feeds};
    my %output;
    for my $lang (@languages) {
        $output{$lang} = render_feed( $feeds->{$lang}, $lang, $rows );
    }
    for my $lang (@languages) {
        write_file( $feeds->{$lang}, $output{$lang} );
        logi("Rebuilt feed: $feeds->{$lang}");
    }
}

main();
