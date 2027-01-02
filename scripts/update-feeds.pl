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
# Insert a single RSS item from interactive input. Prefer each article's
# edition date. The full rebuild, when available, uses the HTML as the
# authoritative source of titles, dates, summaries and preview images.
#
# Usage:
#   update-feeds.pl [--replace]
#
# Options:
#   --replace   If an item with the same link already exists,
#               replace it. Without this flag, existing links
#               are kept and reported.
#
# Behavior:
#   - Detects available feed targets under ../feeds
#   - Asks for one article slug per language
#   - Uses the full rebuild when available
#   - In standalone mode, prepares both feeds before writing either one

use strict;
use warnings;

use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempfile);
use Getopt::Long;
use Time::Local qw(timegm);

# Feed files are UTF-8; keep interactive I/O in the same encoding.
binmode STDIN,  ':encoding(UTF-8)';
binmode STDOUT, ':encoding(UTF-8)';
binmode STDERR, ':encoding(UTF-8)';

my $replace_existing = 0;
GetOptions( 'replace' => \$replace_existing )
  or die "Usage: update-feeds.pl [--replace]\n";
die "Usage: update-feeds.pl [--replace]\n" if @ARGV;

my $root_dir =
  File::Spec->catdir( ( File::Spec->splitpath($0) )[1] || '.', '..' );
my $feeds_dir    = File::Spec->catdir( $root_dir, 'feeds' );
my $articles_dir = File::Spec->catdir( $root_dir, 'articles' );

sub logi { print "[INFO] $_[0]\n"; }

sub logw {
    print {*STDERR} "[WARN] $_[0]\n";
}
sub die_tool { die "[ERROR] $_[0]\n"; }

sub question {
    my ( $message, $default ) = @_;
    my $suffix =
      defined $default && length $default
      ? " [$default]"
      : '';
    print "$message$suffix: ";
    my $input = <STDIN>;
    defined $input
      or die_tool("Could not read input.");
    chomp $input;
    return length $input ? $input : $default;
}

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

sub normalize_slug {
    my ($s) = @_;
    $s //= '';
    $s =~ s/^\s+|\s+$//g;
    $s = lc $s;
    return $s;
}

sub iso_to_epoch {
    my ($s) = @_;
    return unless defined $s;
    if (
        $s =~ m{^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2}):(\d{2})
  (Z|([+-])(\d{2}):(\d{2}))?$}x
      )
    {
        my ( $Y, $M, $D, $h, $m, $sec, undef, $sign, $oh, $om ) =
          ( $1, $2, $3, $4, $5, $6, $7, $8, $9, ${10} );
        return if defined $oh && ( $oh > 23 || $om > 59 );
        my $epoch = timegm( $sec, $m, $h, $D, $M - 1, $Y );
        if ( defined $sign && defined $oh ) {
            my $ofs = $oh * 3600 + $om * 60;
            $epoch -= ( $sign eq '+' ) ? $ofs : -$ofs;
        }
        return $epoch;
    }
    if ( $s =~ /^(\d{4})-(\d{2})-(\d{2})$/ ) {
        return timegm( 0, 0, 0, $3, $2 - 1, $1 );
    }
    return;
}

sub rfc2822_from_ts_locale {
    my ($t)     = @_;
    my @wday_en = qw(Sun Mon Tue Wed Thu Fri Sat);
    my @mon_en  = qw(Jan Feb Mar Apr May Jun Jul
      Aug Sep Oct Nov Dec);
    my ( $sec, $min, $hour, $mday, $mon, $year, $wday ) = gmtime($t);
    $year += 1900;
    return sprintf( '%s, %02d %s %d %02d:%02d:%02d GMT',
        $wday_en[$wday], $mday, $mon_en[$mon], $year, $hour, $min, $sec );
}

sub extract_datetime_from_article {
    my ($path) = @_;
    return unless -e $path;
    my $html = read_file($path);
    my ($header) = $html =~
      m{<header\b[^>]*\sid\s*=\s*["']article-header["'][^>]*>(.*?)</header>}is;
    $html = $header if defined $header;
    my ($first) = $html =~ /(<time\b[^>]*>)/i;
    my ($iso) = ( $first // '' ) =~ /\sdatetime\s*=\s*["']([^"']+)["']/i;
    die_tool("Missing edition date in $path") unless defined $iso;
    return $iso;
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
    die_tool( "No supported feed file found" . " under $feeds_dir" );
}

# The standalone helper accepts the GMT date format used by these feeds.
# Compare numeric instants, never translated day or month names.
sub feed_epoch {
    my ( $stamp, $path ) = @_;
    my ( $day, $name, $year, $h, $m, $s ) = $stamp =~
      /\A\w{3}, (\d\d?) ([A-Z][a-z]{2}) (\d{4}) (\d\d):(\d\d):(\d\d) GMT\z/;
    my %months;
    @months{qw(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)} = ( 0 .. 11 );
    my $epoch;
    if ( defined $name && exists $months{$name} ) {
        $epoch = eval { timegm( $s, $m, $h, $day, $months{$name}, $year ) };
    }
    die_tool("Invalid feed date in $path: $stamp") unless defined $epoch;
    return $epoch;
}

sub existing_item {
    my ( $content, $slug ) = @_;
    # Match the item link only, including links from earlier deployments.
    my $pattern = qr{<link>\s*(?:[.]/[.][.]|(?:https?:)?//[^<\s]+)?
        /articles/\Q$slug\E[.]html\s*</link>}x;
    my @matches = grep { $_ =~ $pattern }
      $content =~ m{(<item\b[^>]*>.*?</item>)}gs;
    die_tool("Duplicate items for $slug") if @matches > 1;
    return $matches[0];
}

sub prepare_update {
    my (%args) = @_;
    my $path    = $args{path};
    my $content = $args{content};
    my $item    = $args{item};
    my $guid    = "/articles/$args{slug}.html";
    my $link    = "https://uhden.dev$guid";
    my $title   = xml_escape( $args{title} );
    my $desc    = xml_escape( $args{description} );
    my $epoch   = eval { iso_to_epoch( $args{iso} ) };
    die_tool("A valid ISO edition date is required for $path")
      unless defined $epoch;

    my $pub = rfc2822_from_ts_locale($epoch);
    my ($built) = $content =~ m{<lastBuildDate>([^<]+)</lastBuildDate>};
    if ( !defined $item && defined $built
        && $epoch > feed_epoch( $built, $path ) )
    {
        $content =~ s{<lastBuildDate>[^<]+</lastBuildDate>}
          {<lastBuildDate>$pub</lastBuildDate>};
    }

    # Inspect the complete channel even when the new item will be first.
    $content =~ m{<channel\b[^>]*>} or die_tool("No channel in $path");
    my $opens  = () = $content =~ m{<item\b}g;
    my $closes = () = $content =~ m{</item>}g;
    my $seen = 0;
    my $position;
    while ( $content =~ m{[ \t]*<item\b[^>]*>(.*?)</item>}gs ) {
        ++$seen;
        my ( $start, $entry ) = ( $-[0], $1 );
        my ($when) = $entry =~ m{<pubDate>([^<]+)</pubDate>};
        my ($slug) = $entry =~ m{<link>[^<]*/articles/([^<]+)[.]html\s*</link>};
        die_tool("Missing item date or link in $path")
          unless defined $when && defined $slug;
        my $other = feed_epoch( $when, $path );
        if ( $other < $epoch || ( $other == $epoch && $slug gt $args{slug} ) ) {
            $position //= $start;
        }
    }
    die_tool("Unbalanced items in $path")
      if $seen != $opens || $seen != $closes;
    $content =~ m{[ \t]*</channel>} or die_tool("No closing channel in $path");
    $position //= $-[0];

    if ( defined $item ) {
        # Preserve the edition date, GUID, position and extension elements.
        my $start = index( $content, $item );
        my $size = length $item;
        my %fields = ( title => $title, link => $link, description => $desc );
        for my $field ( sort keys %fields ) {
            $item =~ s{<$field>.*?</$field>}{<$field>$fields{$field}</$field>}s
              or die_tool("Missing $field for $link in $path");
        }
        substr( $content, $start, $size, $item );
        return $content;
    }

    $item = join '',
      "    <item>\n",
      "      <title>$title</title>\n",
      "      <link>$link</link>\n",
      "      <description>$desc</description>\n",
      "      <pubDate>$pub</pubDate>\n",
      "      <guid isPermaLink=\"false\">$guid</guid>\n",
      "    </item>\n";
    substr( $content, $position, 0 ) = $item;
    return $content;
}

sub main {
    my $feeds  = detect_feeds();
    my $has_es = exists $feeds->{es} ? 1 : 0;

    my $slug_en =
      normalize_slug( question( 'English slug (without .html)', '' ) );
    length $slug_en
      or die_tool('English slug is required.');
    $slug_en =~ /^[a-z0-9][a-z0-9-]*$/
      or die_tool( "English slug may only contain lowercase letters,"
          . " digits, and hyphens." );
    my $slug_es = undef;
    if ($has_es) {
        $slug_es = normalize_slug(
            question( 'Spanish slug (without .html)', "$slug_en-es" ) );
        length $slug_es
          or die_tool('Spanish slug is required.');
        $slug_es =~ /^[a-z0-9][a-z0-9-]*$/
          or die_tool( "Spanish slug may only contain lowercase letters,"
              . " digits, and hyphens." );
    }

    my %slugs = ( en => $slug_en );
    $slugs{es} = $slug_es if $has_es;
    my @languages = sort keys %slugs;
    my $rebuild =
      File::Spec->catfile( $root_dir, 'scripts', 'rebuild-feeds.pl' );
    my $automatic = -f $rebuild;
    my ( %articles, %content, %items );
    for my $lang (@languages) {
        my $slug = $slugs{$lang};
        my $page = File::Spec->catfile( $articles_dir, "$slug.html" );
        die_tool('Reserved article slug: index') if $slug eq 'index';
        if ( $automatic && !-f $page ) {
            die_tool("Missing article: $page");
        }
        $articles{$lang} = $page;
        $content{$lang}  = read_file( $feeds->{$lang} );
        $items{$lang}    = existing_item( $content{$lang}, $slug );
        if ( !$replace_existing && defined $items{$lang} ) {
            logw("Feed already has $slug (use --replace to replace)");
            return;
        }
    }

    if ($automatic) {
        # A full rebuild takes its metadata from the actual pages.
        my $rc = system( $^X, $rebuild );
        die_tool("Could not run $rebuild: $!") if $rc == -1;
        die_tool( "Rebuild script terminated by signal " . ( $rc & 127 ) )
          if $rc & 127;
        die_tool( "Rebuild script exited with code " . ( $rc >> 8 ) ) if $rc;
        return;
    }

    my %labels = ( en => 'English', es => 'Spanish' );
    my ( %titles, %descriptions, %dates, %prepared );
    for my $lang (@languages) {
        $titles{$lang} = question( "Title ($labels{$lang})", '' );
        $descriptions{$lang} = question( "Description ($labels{$lang})", '' );
        $dates{$lang} = extract_datetime_from_article( $articles{$lang} );
    }
    $dates{en} //= $dates{es}
      // question( 'Publication date ISO (e.g., 2025-03-06)', '' );

    # A bad second feed or a concurrent edit during the prompts must
    # stop the update before the first file is replaced.
    for my $lang (@languages) {
        my $path = $feeds->{$lang};
        die_tool("Feed changed while editing: $path")
          if read_file($path) ne $content{$lang};
        $prepared{$lang} = prepare_update(
            path        => $path,
            content     => $content{$lang},
            item        => $items{$lang},
            slug        => $slugs{$lang},
            title       => $titles{$lang},
            description => $descriptions{$lang},
            iso         => $dates{$lang} // $dates{en},
        );
    }
    for my $lang (@languages) {
        write_file( $feeds->{$lang}, $prepared{$lang} );
        logi("Updated feed: $feeds->{$lang}");
    }
}

main();
