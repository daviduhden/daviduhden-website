#!/usr/bin/perl
# Regression tests for scripts/rebuild-feeds.pl (daviduhden-website).
# All work happens in isolated temporary fixtures.

use strict;
use warnings;

use Carp qw(croak);
use FindBin;
use lib "$FindBin::Bin/lib";
use Test::More;
use TestSite qw(fixture slurp);
use File::Spec;

sub article {
    my (%a)   = @_;
    my $lang  = $a{lang}  // 'en';
    my $time  = $a{time}  // '2026-01-02';
    my $title = $a{title} // 'Title';
    my $desc  = $a{desc}  // 'Description';
    return
        "<!DOCTYPE html>\n<html lang=\"$lang\">\n<head>\n"
      . "<meta charset=\"utf-8\">\n"
      . "<meta name=\"description\" content=\"$desc\">\n"
      . "</head>\n<body>\n<article>\n"
      . "<header id=\"article-header\">\n<h1>$title</h1>\n"
      . "<p class=\"meta\"><time datetime=\"$time\">x</time></p>\n"
      . "</header>\n</article>\n</body>\n</html>\n";
}

sub feed {
    my (%a)   = @_;
    my $self  = $a{self}  // '/feeds/blog.xml';
    my $title = $a{title} // 'Test Blog';
    return <<"XML";
<?xml version="1.0" encoding="UTF-8"?>
<rss xmlns:atom="http://www.w3.org/2005/Atom" version="2.0">
  <channel>
    <title>$title</title>
    <link>/blog.html</link>
    <description>Channel description</description>
    <lastBuildDate>Thu, 01 Jan 2026 00:00:00 GMT</lastBuildDate>
    <atom:link href="$self" rel="self" type="application/rss+xml"/>
  </channel>
</rss>
XML
}

sub run_rebuild {
    my ( $dir, @args ) = @_;
    my $script = File::Spec->catfile( $dir, 'scripts', 'rebuild-feeds.pl' );
    my $r      = TestSite::run( $^X, $script, @args );
    return ( $r, $dir );
}

sub item_slugs {
    my ($xml) = @_;
    my @s = $xml =~ m{<link>https://uhden[.]dev/articles/([^<]+)\.html</link>}g;
    return @s;
}

# --- deterministic ordering -----------------------------------------
{
    my $dir = fixture(
        'feeds/blog.xml'  => feed(),
        'articles/b.html' => article( time => '2026-01-01' ),
        'articles/a.html' => article( time => '2026-01-01' ),
        'articles/c.html' => article( time => '2026-02-01' ),
    );
    my ( $r, $d ) = run_rebuild($dir);
    is( $r->{status}, 0, 'rebuild succeeds' )
      or diag( $r->{stdout} . $r->{stderr} );
    my @slugs = item_slugs( slurp("$d/feeds/blog.xml") );
    is_deeply( \@slugs, [ 'c', 'a', 'b' ], 'date desc, slug asc' );
}

# --- reproducibility across run, TZ and locale ----------------------
{
    my $dir = fixture(
        'feeds/blog.xml'  => feed(),
        'articles/a.html' => article( time => '2026-01-01' ),
        'articles/b.html' => article( time => '2026-01-01' ),
    );
    my $script = File::Spec->catfile( $dir, 'scripts', 'rebuild-feeds.pl' );
    my $file   = "$dir/feeds/blog.xml";
    is( TestSite::run( $^X, $script )->{status}, 0, 'initial generation' );
    my $first = slurp($file);
    is( TestSite::run( $^X, $script )->{status}, 0, 'repeat generation' );
    is( slurp($file), $first, 'repeated run identical' );
    local $ENV{TZ}     = 'Asia/Tokyo';
    local $ENV{LC_ALL} = 'C';
    is( TestSite::run( $^X, $script )->{status}, 0, 'generation in another TZ' );
    is( slurp($file), $first, 'TZ/locale independent' );
}

# --- numeric timezone offsets are applied correctly -----------------
{
    my $dir = fixture(
        'feeds/blog.xml'   => feed(),
        'articles/tz.html' => article( time => '2026-01-01T12:00:00+02:30' ),
    );
    my ( $r, $d ) = run_rebuild($dir);
    is( $r->{status}, 0, 'rebuild succeeds with numeric offset' );
    like(
        slurp("$d/feeds/blog.xml"),
        qr{<pubDate>Thu, 01 Jan 2026 09:30:00 GMT</pubDate>},
        'offset minutes are subtracted'
    );
}

# --- escaping / entities --------------------------------------------
{
    my $dir = fixture(
        'feeds/blog.xml'  => feed(),
        'articles/x.html' => article(
            title => 'A & B',
            desc  => 'd &amp; d &lt;e&gt;'
        ),
    );
    my ( $r, $d ) = run_rebuild($dir);
    is( $r->{status}, 0, 'rebuild succeeds' );
    my $xml = slurp("$d/feeds/blog.xml");
    like( $xml, qr{<title>A &amp; B</title>}, 'escaped once' );
    unlike( $xml, qr{&amp;amp;}, 'no double encoding' );
    like(
        $xml,
        qr{<description>d &amp; d &lt;e&gt;</description>},
        'entities decoded then re-escaped'
    );
}

# --- meta descriptions with apostrophes and mixed attributes --------
{
    my $reversed = <<'HTML';
<!DOCTYPE html>
<html lang="en">
<head>
<meta content="A &amp; B's summary" name="description">
</head>
<body>
<header id="article-header"><h1>Reversed</h1>
<p><time datetime="2026-01-03">x</time></p></header>
</body>
</html>
HTML
    my $single = <<'HTML';
<!DOCTYPE html>
<html lang="en">
<head>
<meta name='description' content='Single &amp; quoted summary'>
</head>
<body>
<header id="article-header"><h1>Single</h1>
<p><time datetime="2026-01-04">x</time></p></header>
</body>
</html>
HTML
    my $dir = fixture(
        'feeds/blog.xml'           => feed(),
        'articles/apostrophe.html' => article(
            desc => "GNU's FSDG and the FSF's RYF"
        ),
        'articles/reversed.html' => $reversed,
        'articles/single.html'   => $single,
    );
    my ( $r, $d ) = run_rebuild($dir);
    is( $r->{status}, 0, 'rebuild succeeds with mixed meta attributes' );
    my $xml = slurp("$d/feeds/blog.xml");
    like(
        $xml,
        qr{<description>GNU's FSDG and the FSF's RYF</description>},
        'apostrophe does not truncate the description'
    );
    like(
        $xml,
        qr{<description>A &amp; B's summary</description>},
        'content-before-name attribute order is accepted'
    );
    like(
        $xml,
        qr{<description>Single &amp; quoted summary</description>},
        'single-quoted meta attributes are accepted'
    );
}

# --- invalid XML character references are sanitized -----------------
{
    my $dir = fixture(
        'feeds/blog.xml'    => feed(),
        'articles/bad.html' => article(
            title => 'bad &#0; &#xD800; &#x110000; references'
        ),
    );
    my ( $r, $d ) = run_rebuild($dir);
    is( $r->{status}, 0, 'rebuild succeeds with invalid references' );
    my $raw = slurp("$d/feeds/blog.xml");
    unlike( $raw, qr/\x00/,      'NUL is not emitted' );
    unlike( $raw, qr/&#0;/,      'invalid zero reference is not emitted' );
    unlike( $raw, qr/&#xD800;/i, 'surrogate is not emitted' );
    like( $raw, qr/\xef\xbf\xbd/, 'replacement character is used' );
}

# --- literal control characters from the feed and from HTML ----------
{
    my $dir = fixture(
        'feeds/blog.xml' => feed( title => "Channel\x00title" ),
        'articles/a.html' => article(
            title => "Before\x{01}after",
            desc  => "Notes\x08 &amp; examples",
        ),
    );
    my ($r) = run_rebuild($dir);
    is( $r->{status}, 0, 'handle literal control characters' );
    my $xml = slurp("$dir/feeds/blog.xml");
    like( $xml, qr{<title>Channel\xef\xbf\xbdtitle</title>},
        'remove an invalid channel character' );
    like( $xml, qr{<title>Before\xef\xbf\x{bd}after</title>},
        'replace a literal control character in an article title' );
    like( $xml, qr{<description>Notes\xef\xbf\xbd &amp; examples</description>},
        'escape the cleaned description once' );
}

# --- channel entity preservation ------------------------------------
{
    my $dir = fixture(
        'feeds/blog.xml'  => feed( title => 'A &amp; B' ),
        'articles/a.html' => article(),
    );
    my ( $r, $d ) = run_rebuild($dir);
    my $xml = slurp("$d/feeds/blog.xml");
    like( $xml, qr{<title>A &amp; B</title>}, 'channel entity kept' );
    unlike( $xml, qr{&amp;amp;}, 'no double encoding' );
}

# --- English and Spanish feeds are separated ------------------------
{
    my $dir = fixture(
        'feeds/blog.xml'    => feed(),
        'feeds/blog-es.xml' => feed( self => '/feeds/blog-es.xml' ),
        'articles/en.html'  => article( lang => 'en', title => 'EN' ),
        'articles/es.html'  => article( lang => 'es', title => 'ES' ),
    );
    my ( $r, $d ) = run_rebuild($dir);
    is( $r->{status}, 0, 'rebuild succeeds' );
    my @en = item_slugs( slurp("$d/feeds/blog.xml") );
    my @es = item_slugs( slurp("$d/feeds/blog-es.xml") );
    is_deeply( \@en, ['en'], 'english feed has only english article' );
    is_deeply( \@es, ['es'], 'spanish feed has only spanish article' );
    like( slurp("$d/feeds/blog.xml"), qr{<language>en</language>}, 'English' );
    like( slurp("$d/feeds/blog-es.xml"), qr{<language>es</language>}, 'Spanish' );
}

# --- index.html ignored, atomic mode, no temp files -----------------
{
    my $dir = fixture(
        'feeds/blog.xml'      => feed(),
        'articles/index.html' => article( title => 'Index' ),
        'articles/a.html'     => article( title => 'A' ),
    );
    my $file = "$dir/feeds/blog.xml";
    chmod 0640, $file;
    my ( $r, $d ) = run_rebuild($dir);
    is( $r->{status}, 0, 'rebuild succeeds' );
    is_deeply( [ item_slugs( slurp($file) ) ], ['a'], 'index.html skipped' );
    is( ( stat $file )[2] & 07777, 0640, 'mode preserved' );
    opendir my $dh, "$dir/feeds" or croak $!;
    my @tmp = grep { /^\.tmp-/ } readdir $dh;
    closedir $dh;
    is_deeply( \@tmp, [], 'no temp files left' );
}

# --- empty articles directory ---------------------------------------
{
    my $dir  = fixture( 'feeds/blog.xml' => feed() );
    mkdir "$dir/articles" or croak "mkdir articles: $!";
    my $file = "$dir/feeds/blog.xml";
    my ( $r, $d ) = run_rebuild($dir);
    is( $r->{status}, 0, 'rebuild succeeds with no articles' );
    my $first = slurp($file);
    unlike( $first, qr/<item>/, 'no items' );
    like(
        $first,
        qr{<lastBuildDate>Thu, 01 Jan 2026 00:00:00 GMT</lastBuildDate>},
        'empty feed keeps its existing lastBuildDate'
    );
    my ($repeat) = run_rebuild($d);
    is( $repeat->{status}, 0, 'empty feed rebuild succeeds again' );
    is( slurp($file), $first, 'empty feed output is deterministic' );
}

# --- UTF-8 ----------------------------------------------------------
{
    my $dir = fixture(
        'feeds/blog.xml'  => feed(),
        'articles/u.html' => article( title => "Caf\x{e9} \x{263A}" ),
    );
    my ( $r, $d ) = run_rebuild($dir);
    is( $r->{status}, 0, 'rebuild succeeds with UTF-8' );
    my $raw = slurp("$d/feeds/blog.xml");
    like( $raw, qr/Caf\xc3\xa9/,  'é encoded as UTF-8' );
    like( $raw, qr/\xe2\x98\xba/, '☺ encoded as UTF-8' );
}

# --- missing feed is an error ---------------------------------------
{
    my $dir    = fixture( 'articles/a.html' => article() );
    my $script = File::Spec->catfile( $dir, 'scripts', 'rebuild-feeds.pl' );
    my $r      = TestSite::run( $^X, $script );
    isnt( $r->{status}, 0, 'missing feed fails' );
    like( $r->{stderr}, qr/No supported feed files found/, 'clear error' );
}

# --- optional absolute base URL; GUIDs stay stable ------------------
{
    my $dir = fixture(
        'feeds/blog.xml'  => feed(),
        'articles/a.html' => article(),
    );
    my ( $r, $d ) = run_rebuild( $dir, '--base-url', 'https://example.org' );
    is( $r->{status}, 0, 'base-url run succeeds' );
    my $xml = slurp("$d/feeds/blog.xml");
    like(
        $xml,
        qr{<link>https://example\.org/articles/a\.html</link>},
        'item link made absolute'
    );
    like(
        $xml,
        qr{<link>https://example\.org/blog\.html</link>},
        'channel link made absolute'
    );
    like(
        $xml,
        qr{<atom:link href="https://example\.org/feeds/blog\.xml"},
        'atom self link made absolute'
    );
    like(
        $xml,
        qr{<guid isPermaLink="false">/articles/a\.html</guid>},
        'guid stays root-relative and stable'
    );
}

# --- migrate earlier deployments without accumulating old prefixes ---
{
    my $channel = feed();
    $channel =~ s{<link>/blog[.]html</link>}
      {<link>//old.example/site/blog.html</link>};
    $channel =~ s{<atom:link [^>]+/>}{
        <atom:link href="/elsewhere/feeds/news.xml" rel="alternate"/>
        <atom:link rel='self' href = '//old.example/site/feeds/blog.xml'/>
    };
    my $dir = fixture(
        'feeds/blog.xml'  => $channel,
        'articles/a.html' => article(),
    );
    my @args = ( '--base-url', 'https://mirror.example/news/' );
    my ($r) = run_rebuild( $dir, @args );
    is( $r->{status}, 0, 'move a protocol-relative channel to a new mirror' );
    my $first = slurp("$dir/feeds/blog.xml");
    like( $first, qr{<link>https://mirror[.]example/news/blog[.]html</link>},
        'use the self link to remove the previous origin and prefix' );
    unlike( $first, qr{old[.]example}, 'old host removed' );
    ($r) = run_rebuild( $dir, @args );
    is( $r->{status}, 0, 'repeat the mirror deployment' );
    is( slurp("$dir/feeds/blog.xml"), $first, 'mirror prefix remains stable' );
    ($r) = run_rebuild($dir);
    is( $r->{status}, 0, 'restore canonical links' );
    like( slurp("$dir/feeds/blog.xml"),
        qr{<link>https://uhden[.]dev/blog[.]html</link>},
        'canonical channel has no deployment prefix' );
}

# A later revision must change freshness without reordering old posts.
{
    my $html = article( time => '2025-01-02' );
    $html =~ s{</head>}{
        <meta content='2026-02-01T02:30:00+02:30' property="article:modified_time">
        <meta property="og:image" content="https://uhden.dev/images/example.png">
        <meta property="og:image:width" content="500">
        <meta property="og:image:height" content="375">
        </head>
    };
    $html =~ s{datetime="2025-01-02"}{datetime='2025-01-02'};
    $html =~ s{</header>}{<time datetime="2026-02-01">later</time></header>};
    my $dir = fixture(
        'feeds/blog.xml'    => feed(),
        'articles/old.html' => $html,
        'articles/new.html' => article(),
    );
    my ($r) = run_rebuild($dir);
    is( $r->{status}, 0, 'revision metadata accepted' ) or diag $r->{stderr};
    my $xml = slurp("$dir/feeds/blog.xml");
    is_deeply( [item_slugs($xml)], [qw(new old)], 'edition order unchanged' );
    like( $xml, qr{<pubDate>Thu, 02 Jan 2025 00:00:00 GMT</pubDate>},
        'first date is stable regardless of quoting' );
    like( $xml, qr{<atom:updated>2026-02-01T00:00:00Z</atom:updated>},
        'revision in UTC' );
    like( $xml, qr{<lastBuildDate>Sun, 01 Feb 2026 00:00:00 GMT</lastBuildDate>},
        'latest change across items' );
    like( $xml, qr{<media:thumbnail url="https://uhden[.]dev/images/example[.]png" width="500" height="375"/>},
        'absolute local thumbnail with dimensions' );
    like( $xml, qr{<atom:link href="https://uhden[.]dev/feeds/blog[.]xml"},
        'absolute subscription URL' );
    my @args = ( '--base-url', 'https://example.org/news/' );
    my ($mirror) = run_rebuild( $dir, @args );
    is( $mirror->{status}, 0, 'mirror prefix accepted' );
    my $first = slurp("$dir/feeds/blog.xml");
    like( $first, qr{<link>https://example[.]org/news/blog[.]html</link>},
        'channel under prefix' );
    like( $first, qr{url="https://example[.]org/news/images/example[.]png"},
        'preview under prefix' );
    my ($again) = run_rebuild( $dir, @args );
    is( $again->{status}, 0, 'mirror regenerated' );
    is( slurp("$dir/feeds/blog.xml"), $first, 'prefix never doubles' );
    my ($rel) = run_rebuild( $dir, '--relative-links' );
    is( $rel->{status}, 0, 'relative mirror mode' );
    my $relative = slurp("$dir/feeds/blog.xml");
    like( $relative, qr{<link>/blog[.]html</link>}, 'previous prefix removed' );
    like( $relative, qr{<link>/articles/old[.]html</link>}, 'relative article' );
    like( $relative, qr{<guid isPermaLink="false">/articles/old[.]html</guid>},
        'same stable GUID across modes' );
    my ($bad) = run_rebuild( $dir, '--base-url', 'https://example.org/?q=a&b' );
    isnt( $bad->{status}, 0, 'base URL cannot inject XML or a query' );
    is( slurp("$dir/feeds/blog.xml"), $relative, 'invalid URL did not rewrite' );
}

{
    my $dir = fixture( 'feeds/blog.xml' => feed() );
    my ($r) = run_rebuild($dir);
    isnt( $r->{status}, 0, 'missing article directory is not an empty site' );
    is( slurp("$dir/feeds/blog.xml"), feed(), 'existing channel preserved' );
}

for my $bad ( '', 'yesterday', '2026-02-30', '2026-01-04T00:00:00+01:60' ) {
    my $html = article( time => $bad );
    $html =~ s{</header>}{<time datetime="2026-05-01">later</time></header>};
    my $dir = fixture(
        'feeds/blog.xml'     => feed(),
        'articles/date.html' => $html,
    );
    my ($r) = run_rebuild($dir);
    isnt( $r->{status}, 0, 'invalid date rejected without using checkout time' );
    like( $r->{stderr}, qr{edition date.*date[.]html}, 'names offending file' );
    is( slurp("$dir/feeds/blog.xml"), feed(), 'old feed left intact' );
}

{
    my $bad = feed();
    $bad =~ s{</channel>}{}s;
    my $dir = fixture(
        'feeds/blog.xml'    => feed(),
        'feeds/blog-es.xml' => $bad,
        'articles/a.html'    => article(),
    );
    my ($r) = run_rebuild($dir);
    isnt( $r->{status}, 0, 'reject an incomplete second channel' );
    like( $r->{stderr}, qr{incomplete channel .*blog-es[.]xml}s,
        'name the damaged channel' );
    is( slurp("$dir/feeds/blog.xml"), feed(), 'no partial rebuild' );
    is( slurp("$dir/feeds/blog-es.xml"), $bad, 'damaged feed preserved' );
}

done_testing();
