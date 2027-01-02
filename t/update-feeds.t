#!/usr/bin/perl
# Regression tests for scripts/update-feeds.pl (daviduhden-website).

use strict;
use warnings;

use FindBin;
use lib "$FindBin::Bin/lib";
use Test::More;
use TestSite qw(fixture run_input slurp spew);
use File::Spec;

sub feed {
    my (%a)  = @_;
    my $self = $a{self} // '/feeds/blog.xml';
    my $body = $a{body} // '';
    return <<"XML";
<?xml version="1.0" encoding="UTF-8"?>
<rss xmlns:atom="http://www.w3.org/2005/Atom" version="2.0">
  <channel>
    <title>Blog</title>
    <link>/blog.html</link>
    <description>Desc</description>
    <lastBuildDate>Thu, 01 Jan 2026 00:00:00 GMT</lastBuildDate>
    <atom:link href="$self" rel="self" type="application/rss+xml"/>
$body  </channel>
</rss>
XML
}

sub item {
    my (%a) = @_;
    return
        "    <item>\n"
      . "      <title>$a{title}</title>\n"
      . "      <link>$a{link}</link>\n"
      . "      <description>$a{desc}</description>\n"
      . "      <pubDate>$a{pub}</pubDate>\n"
      . "      <guid isPermaLink=\"false\">$a{link}</guid>\n"
      . "    </item>\n";
}

sub run_update {
    my ( $dir, $input, @args ) = @_;
    my $script = File::Spec->catfile( $dir, 'scripts', 'update-feeds.pl' );
    return run_input( $input, $^X, $script, @args );
}

sub strip_rebuild {
    my ($dir) = @_;
    unlink File::Spec->catfile( $dir, 'scripts', 'rebuild-feeds.pl' );
}

# --- insert English and Spanish items (no rebuild) ------------------
{
    my $dir = fixture(
        'feeds/blog.xml'    => feed(),
        'feeds/blog-es.xml' => feed( self => '/feeds/blog-es.xml' ),
    );
    strip_rebuild($dir);
    my $r = run_update( $dir,
        "newart\nnewart-es\nEN & T\nEN & D\nES T\nES D\n2026-03-04\n" );
    is( $r->{status}, 0, 'insert succeeds' ) or diag( $r->{stderr} );
    my $en = slurp("$dir/feeds/blog.xml");
    my $es = slurp("$dir/feeds/blog-es.xml");
    like( $en, qr{<link>https://uhden[.]dev/articles/newart\.html</link>},
        'english item link' );
    like( $en, qr{<title>EN &amp; T</title>}, 'english title escaped' );
    like( $es, qr{<link>https://uhden[.]dev/articles/newart-es\.html</link>},
        'spanish item link' );
    like( $es, qr{<title>ES T</title>}, 'spanish title' );
    like( $en, qr{<guid isPermaLink="false">/articles/newart\.html</guid>},
        'guid stable' );
}

# --- validate both standalone updates before replacing either file --
{
    my $pub = 'Thu, 01 Jan 2026 00:00:00 GMT';
    my $first = item( title => 'First', link => '/articles/first-es.html',
        desc => 'Notes', pub => $pub );
    my $last = item( title => 'Last', link => '/articles/last-es.html',
        desc => 'Notes', pub => $pub );
    my $previous = item( title => 'Old', link => '/articles/pair-es.html',
        desc => 'Notes', pub => $pub );
    my $unclosed = feed( body => $first );
    $unclosed =~ s{</channel>}{};
    my $incomplete = feed( body => $first );
    $incomplete =~ s{</item>}{};
    my $bad_date = feed( body => $first );
    $bad_date =~ s{<pubDate>.*?</pubDate>}{<pubDate>invalid</pubDate>};
    $last =~ s{<pubDate>.*?</pubDate>}{};
    $previous =~ s{<description>.*?</description>}{};
    for my $case (
        [ 'missing closing channel', $unclosed ],
        [ 'missing closing item', $incomplete ],
        [ 'invalid date', $bad_date ],
        [ 'missing later date', feed( body => $first . $last ) ],
        [ 'incomplete replacement', feed( body => $previous ), '--replace' ],
      )
    {
        my ( $label, $es, @args ) = @{$case};
        my $dir = fixture(
            'feeds/blog.xml'    => feed(),
            'feeds/blog-es.xml' => $es,
        );
        strip_rebuild($dir);
        my $r = run_update( $dir,
            "pair\n\nEnglish\nEN\nSpanish\nES\n2026-03-04\n", @args );
        isnt( $r->{status}, 0, "reject $label in the second feed" );
        like( $r->{stderr}, qr{blog-es[.]xml}, 'report the failing feed' );
        is( slurp("$dir/feeds/blog.xml"), feed(),
            "$label leaves the English feed intact" );
        is( slurp("$dir/feeds/blog-es.xml"), $es,
            "$label leaves the Spanish feed intact" );
    }
}

{
    my $existing = item(
        title => 'Spanish',
        link  => '//mirror.example/news/articles/pair-es.html',
        desc  => 'Text',
        pub   => 'Thu, 01 Jan 2026 00:00:00 GMT',
    );
    my $es = feed( body => $existing );
    my $dir = fixture(
        'feeds/blog.xml'    => feed(),
        'feeds/blog-es.xml' => $es,
    );
    strip_rebuild($dir);
    my $r = run_update( $dir, "pair\n\n" );
    is( $r->{status}, 0, 'keep the pair on a Spanish duplicate' );
    like( $r->{stderr}, qr/Feed already has pair-es/, 'identify the duplicate' );
    unlike( $r->{stdout}, qr/Title \(English\)/, 'skip unnecessary prompts' );
    is( slurp("$dir/feeds/blog.xml"), feed(), 'no partial English insert' );
    is( slurp("$dir/feeds/blog-es.xml"), $es, 'existing Spanish item intact' );
}

# --- non-ASCII input remains valid UTF-8 ----------------------------
{
    my $dir = fixture( 'feeds/blog.xml' => feed() );
    strip_rebuild($dir);
    my $r = run_update( $dir, "unicode\nCaf\xc3\xa9\nDesc\n2026-01-01\n" );
    is( $r->{status}, 0, 'UTF-8 input accepted' ) or diag( $r->{stderr} );
    my $raw = slurp("$dir/feeds/blog.xml");
    like( $raw, qr/Caf\xc3\xa9/, 'input encoded once' );
    unlike( $raw, qr/Caf\xc3\x83\xc2\xa9/, 'input not double encoded' );
}

{
    my $dir = fixture( 'feeds/blog.xml' => feed() );
    strip_rebuild($dir);
    my $r = run_update( $dir, "text\nA\x00 B\nC\x01 & D\tE\n2026-01-01\n" );
    is( $r->{status}, 0, 'handle literal control characters in input' );
    my $xml = slurp("$dir/feeds/blog.xml");
    like( $xml, qr{<title>A\xef\xbf\xbd B</title>}, 'replace NUL' );
    like( $xml, qr{<description>C\xef\xbf\xbd &amp; D\tE</description>},
        'retain legal whitespace and escape once' );
}

# --- existing English link warns ------------------------------------
{
    my $existing = item(
        title => 'Dup',
        link  => '/articles/dup.html',
        desc  => 'd',
        pub   => 'Thu, 01 Jan 2026 00:00:00 GMT'
    );
    my $dir = fixture(
        'feeds/blog.xml'    => feed( body => $existing ),
        'articles/dup.html' => "<html lang=\"en\"><body><article>"
          . "<header id=\"article-header\"><h1>Dup</h1>"
          . "<time datetime=\"2026-01-01\">x</time></header>"
          . "</article></body></html>\n",
    );
    strip_rebuild($dir);
    my $before = slurp("$dir/feeds/blog.xml");
    my $r      = run_update( $dir, "dup\nT\nD\n" );
    is( $r->{status}, 0, 'kept without --replace' );
    like( $r->{stderr}, qr/Feed already has/, 'warning emitted' );
    is( slurp("$dir/feeds/blog.xml"), $before, 'feed unchanged' );
}

# --- numeric timezone offsets are applied correctly -----------------
{
    my $dir = fixture(
        'feeds/blog.xml'     => feed(),
        'articles/offs.html' => "<html lang=\"en\"><body><article>"
          . "<header id=\"article-header\"><h1>Offs</h1>"
          . "<time datetime=\"2026-01-01T12:00:00+02:30\">x</time></header>"
          . "</article></body></html>\n",
    );
    strip_rebuild($dir);
    my $r = run_update( $dir, "offs\nT\nD\n" );
    is( $r->{status}, 0, 'run with numeric offset succeeds' )
      or diag( $r->{stderr} );
    like(
        slurp("$dir/feeds/blog.xml"),
        qr{<pubDate>Thu, 01 Jan 2026 09:30:00 GMT</pubDate>},
        'offset minutes are subtracted'
    );
}

# --- invalid slug rejected ------------------------------------------
{
    my $dir = fixture( 'feeds/blog.xml' => feed() );
    strip_rebuild($dir);
    my $r = run_update( $dir, "Bad Slug\n" );
    isnt( $r->{status}, 0, 'invalid slug rejected' );
    like( $r->{stderr}, qr/may only contain lowercase letters/, 'message' );
}

# --- full run with automatic rebuild --------------------------------
{
    my $dir = fixture(
        'feeds/blog.xml'     => feed(),
        'articles/auto.html' => "<html lang=\"en\"><body><article>"
          . "<header id=\"article-header\"><h1>Auto</h1>"
          . "<time datetime=\"2026-03-04\">x</time></header>"
          . "</article></body></html>\n",
    );
    my $r = run_update( $dir, "auto\n" );
    is( $r->{status}, 0, 'run with rebuild succeeds' ) or diag( $r->{stderr} );
    like(
        slurp("$dir/feeds/blog.xml"),
        qr{<link>https://uhden[.]dev/articles/auto\.html</link>},
        'item present after rebuild'
    );
}

# --- rebuild failures are reported with a non-zero exit -------------
{
    my $dir = fixture(
        'feeds/blog.xml'     => feed(),
        'articles/auto.html' => "<html lang=\"en\"><body><article>"
          . "<header id=\"article-header\"><h1>Auto</h1>"
          . "<time datetime=\"2026-03-04\">x</time></header>"
          . "</article></body></html>\n",
    );
    my $rebuild = File::Spec->catfile( $dir, 'scripts', 'rebuild-feeds.pl' );
    spew( $rebuild, "#!/usr/bin/perl\nexit 7;\n" );
    chmod 0755, $rebuild;

    my $r = run_update( $dir, "auto\n" );
    isnt( $r->{status}, 0, 'rebuild failure makes update-feeds fail' );
    like( $r->{stderr}, qr/Rebuild script exited with code 7/, 'diagnostic' );
    is( slurp("$dir/feeds/blog.xml"), feed(), 'no intermediate write' );
}

{
    my $dir = fixture( 'feeds/blog.xml' => feed() );
    my $r = run_update( $dir, "missing\n" );
    isnt( $r->{status}, 0, 'a rebuild needs a real article' );
    is( slurp("$dir/feeds/blog.xml"), feed(), 'missing source leaves feed alone' );
}

{
    my $pub = 'Thu, 01 Jan 2026 00:00:00 GMT';
    my $first = item( title => 'New', link => '/articles/new.html',
        desc => 'Current', pub => $pub );
    my $dir = fixture( 'feeds/blog.xml' => feed( body => $first ) );
    strip_rebuild($dir);
    my $r = run_update( $dir, "older\nOlder\nSummary\n2025-01-02\n" );
    is( $r->{status}, 0, 'backdated insert' );
    my $xml = slurp("$dir/feeds/blog.xml");
    like( $xml, qr{<title>New</title>.*<title>Older</title>}s, 'newest first' );
    like( $xml, qr{<lastBuildDate>\Q$pub\E</lastBuildDate>}, 'freshness preserved' );
}

for my $prefix ( '', './..', 'https://uhden.dev', 'https://example.org/blog',
    '//example.org/archive' )
{
    my $pub = 'Thu, 01 Jan 2026 00:00:00 GMT';
    my $prior = item( title => 'First', link => '/articles/first.html',
        desc => 'See /articles/other.html', pub => $pub );
    my $existing = item( title => 'Old', link => "$prefix/articles/old.html",
        desc => 'Previous text', pub => $pub );
    my $updated = '<atom:updated>2026-01-02T00:00:00Z</atom:updated>';
    $existing =~ s{</pubDate>}{</pubDate>$updated};
    my $dir = fixture( 'feeds/blog.xml' => feed( body => $prior . $existing ) );
    strip_rebuild($dir);
    my $r = run_update( $dir, "old\nUpdated\nA & B\n2026-03-04\n", '--replace' );
    is( $r->{status}, 0, "replace only the matching item ($prefix)" );
    my $xml = slurp("$dir/feeds/blog.xml");
    like( $xml, qr/\Q$prior\E/, 'unrelated item preserved verbatim' );
    like( $xml, qr{<title>Updated</title>}, 'new title' );
    like( $xml, qr{<description>A &amp; B</description>}, 'escaped summary' );
    like( $xml, qr{<link>https://uhden[.]dev/articles/old[.]html</link>},
        'canonical link' );
    like( $xml, qr{<guid isPermaLink="false">\Q$prefix\E/articles/old[.]html</guid>},
        'original identifier retained' );
    is( scalar( () = $xml =~ m{<pubDate>\Q$pub\E</pubDate>}g ), 2,
        'both publication dates retained' );
    like( $xml, qr{\Q$updated\E}, 'revision metadata retained' );
    unlike( $xml, qr{<title>Old</title>}, 'old item not duplicated' );
}

{
    my $dir = fixture( 'feeds/blog.xml' => feed() );
    strip_rebuild($dir);
    my $r = run_update( $dir, "old\nTitle\nSummary\n\n" );
    isnt( $r->{status}, 0, 'empty date does not publish with the current time' );
    is( slurp("$dir/feeds/blog.xml"), feed(), 'feed unchanged on invalid date' );
}

{
    my $dir = fixture( 'feeds/blog.xml' => feed() );
    strip_rebuild($dir);
    my $r = run_update( $dir, "Index\n" );
    isnt( $r->{status}, 0, 'standalone mode reserves the article index' );
    like( $r->{stderr}, qr{Reserved article slug}s, 'explain the reserved slug' );
    is( slurp("$dir/feeds/blog.xml"), feed(), 'index cannot become an item' );
}

done_testing();
