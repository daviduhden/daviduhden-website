#!/usr/bin/perl
# Regression tests for scripts/validate-website.pl. Isolated HTML
# fixtures require no CSS/JS tooling. DNS and HTTP are simulated.

use strict;
use warnings;

use Cwd qw(abs_path);
use File::Spec;
use FindBin;
use lib "$FindBin::Bin/lib";
use Test::More;
use TestSite       qw(script run slurp spew fixture);
use File::Temp     qw(tempdir);
use File::Path     qw(make_path);
use File::Basename qw(dirname);

my $validator = script('validate-website.pl');

my ($tidy) = grep { -f $_ && -x $_ }
  map { File::Spec->catfile( $_, 'tidy' ) } File::Spec->path();
plan skip_all => 'tidy not available' unless defined $tidy;
$tidy = abs_path($tidy);

sub page {
    my ($body) = @_;
    return
        "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n"
      . "<meta charset=\"utf-8\">\n<title>fixture</title>\n</head>\n"
      . "<body>\n$body\n</body>\n</html>\n";
}

# Write a file and normalize it with tidy so `--check` sees it as clean.
sub write_page {
    my ( $dir, $rel, $body ) = @_;
    my $p = "$dir/$rel";
    make_path( dirname($p) ) if dirname($p) ne $dir;
    spew( $p, page($body) );
    run(
        $tidy,              '-indent', '-quiet',              '-wrap',
        '80',               '-utf8',   '--indent-spaces',     '2',
        '--tidy-mark',      'no',      '--preserve-entities', 'yes',
        '--vertical-space', 'yes',     '-m',                  $p
    );
    return $p;
}

sub check_links {
    my ($dir) = @_;
    return run( $^X, $validator, '--root', $dir, '--check', '--check-links' );
}

sub report_of {
    my ($r)    = @_;
    my ($path) = $r->{stdout} =~ m{Temporary link report written to: ([^\r\n]+)};
    return defined $path ? slurp($path) : q{};
}

# --- valid internal links pass --------------------------------------
{
    my $dir = tempdir( CLEANUP => 1 );
    write_page( $dir, 'index.html', '<p><a href="sub/other.html">x</a></p>' );
    write_page( $dir, 'sub/other.html', '<p>ok</p>' );
    my $r = check_links($dir);
    is( $r->{status}, 0, 'valid internal links pass' )
      or diag( $r->{stdout} . $r->{stderr} );
}

# --- broken internal link fails -------------------------------------
{
    my $dir = tempdir( CLEANUP => 1 );
    write_page( $dir, 'index.html', '<p><a href="missing.html">x</a></p>' );
    my $r = check_links($dir);
    is( $r->{status}, 2, 'broken internal link fails' );
    like( report_of($r), qr/missing\.html/sm, 'report names the link' );
    like( report_of($r), qr/^broken \|/ms,    'report marks it broken' );
}

# --- every picture candidate matters, even with a valid fallback ----
{
    my $dir = tempdir( CLEANUP => 1 );
    write_page( $dir, 'index.html',
        '<picture><source type="image/webp" srcset="small.webp, big.webp 2x">'
        . '<img src="portrait.png" alt="Portrait"></picture>' );
    spew( "$dir/portrait.png", 'fallback' );
    spew( "$dir/small.webp", 'default' );
    my $r = check_links($dir);
    is( $r->{status}, 2, 'missing high-density image fails' );
    like( report_of($r), qr/^broken .*big[.]webp/m, 'missing candidate named' );
    spew( "$dir/big.webp", 'high density' );
    $r = check_links($dir);
    is( $r->{status}, 0, 'all source candidates and fallback present' )
      or diag( $r->{stderr} );
}

# --- links may not escape the root through a sibling prefix ----------
{
    my $parent = tempdir( CLEANUP => 1 );
    my $dir    = "$parent/site";
    my $evil   = "$parent/site-evil";
    make_path($dir);
    make_path($evil);
    spew( "$evil/secret.html", page('<p>secret</p>') );
    write_page( $dir, 'index.html',
        '<p><a href="../site-evil/secret.html">x</a></p>' );

    my $r = check_links($dir);
    is( $r->{status}, 2, 'link outside root prefix fails' );
    like( report_of($r), qr/secret[.]html/, 'report names escaped target' );
}

# --- link fixes do not rewrite unrelated substrings ------------------
{
    my $dir = tempdir( CLEANUP => 1 );
    write_page( $dir, 'index.html',
        '<p><a href="a">a</a> <a href="data.html">d</a></p>'
        . "\n" . '<p><code>&lt;a href="a"&gt;</code></p>'
        . "\n" . '<!-- <a href="a">example</a> -->' );
    write_page( $dir, 'a.html',    '<p>a</p>' );
    write_page( $dir, 'data.html', '<p>data</p>' );

    my $before = check_links($dir);
    is( $before->{status}, 2, 'a proposed correction still fails --check' );
    like( report_of($before), qr/internal-candidate/, 'candidate is reported' );
    like( report_of($before), qr/^broken [|]/m, 'report marks it broken' );
    like( report_of($before), qr/a[.]html [|] internal-candidate/,
        'report records the proposed candidate' );
    my $r = run( $^X, $validator, '--root', $dir, '--apply', '--check-links' );
    is( $r->{status}, 0, 'fixable link applies cleanly' )
      or diag( $r->{stdout} . $r->{stderr} );

    my $html = slurp("$dir/index.html");
    like( $html, qr/href="a[.]html"/,    'broken link rewritten' );
    like( $html, qr/>a<\/a>/, 'visible text stays intact' );
    like( $html, qr/href="data[.]html"/, 'unrelated link preserved' );
    like( $html, qr/&lt;a href="a"&gt;/, 'example preserved' );
    like( $html, qr/<!-- <a href="a">example/, 'comment preserved' );
    unlike( $html, qr/data[.]html[.]html/, 'no substring corruption' );
}

# --- a partial correction must not mask a broken picture source -----
{
    my $dir = tempdir( CLEANUP => 1 );
    write_page( $dir, 'index.html',
        '<p><a href="a">page</a></p>' . "\n"
        . '<picture><source type="image/webp" srcset="a">'
        . '<img src="portrait.png" alt="Portrait"></picture>' );
    write_page( $dir, 'a.html', '<p>a</p>' );
    spew( "$dir/portrait.png", 'fallback' );
    my $r = run( $^X, $validator, '--root', $dir, '--apply', '--check-links' );
    is( $r->{status}, 2, 'still reports the unresolved image' );
    like( $r->{stderr}, qr/Unresolved link after attempted correction: a /,
        'partial repair identifies the remaining link' );
    my $html = slurp("$dir/index.html");
    like( $html, qr/href="a[.]html"/, 'navigation link repaired' );
    like( $html, qr/srcset="a"/, 'picture source left for review' );
}

# --- JavaScript `new URL(...)` is not treated as a CSS url() --------
{
    my $dir = tempdir( CLEANUP => 1 );
    write_page( $dir, 'index.html',
            '<p><a href="a.html">x</a></p>' . "\n"
          . '<script>var u = new URL(window.location.href);'
          . q{var a = ' href="nonexistent"';</script>} );
    write_page( $dir, 'a.html', '<p>ok</p>' );
    my $r = check_links($dir);
    is( $r->{status}, 0, 'new URL(...) in a script is ignored' )
      or diag( $r->{stderr} );
    unlike( report_of($r), qr/window\.location/,
        'script text not treated as a link' );
}

# --- aria-current is accepted despite tidy 5.8 ----------------------
{
    my $dir = tempdir( CLEANUP => 1 );
    write_page( $dir, 'index.html',
        '<p><a href="a.html" aria-current="page">x</a></p>' );
    write_page( $dir, 'a.html', '<p>ok</p>' );
    my $r = check_links($dir);
    is( $r->{status}, 0, 'aria-current does not fail tidy validation' )
      or diag( $r->{stdout} . $r->{stderr} );

    my $apply =
      run( $^X, $validator, '--root', $dir, '--apply', '--check-links' );
    is( $apply->{status}, 0, 'aria-current survives --apply' )
      or diag( $apply->{stdout} . $apply->{stderr} );
    like( slurp("$dir/index.html"),
        qr/aria-current="page"/,
        'aria-current is preserved in the formatted page' );
}

# --- ignored build directories are pruned ---------------------------
{
    my $dir = tempdir( CLEANUP => 1 );
    write_page( $dir, 'index.html', '<p>ok</p>' );
    make_path("$dir/node_modules");
    spew( "$dir/node_modules/broken.html",
        page('<p><a href="missing.html">x</a></p>') );
    my $r = check_links($dir);
    is( $r->{status}, 0, 'node_modules is not validated' )
      or diag( $r->{stdout} . $r->{stderr} );
    unlike( $r->{stdout} . $r->{stderr},
        qr/node_modules/sm, 'node_modules does not appear in the run' );
}

# --- --noapply does not rewrite tracked target files ----------------
{
    my $dir = tempdir( CLEANUP => 1 );
    my $p   = write_page( $dir, 'index.html', '<p><a href="target">x</a></p>' );
    write_page( $dir, 'target.html', '<p>ok</p>' );
    my $before = slurp($p);
    my $r =
      run( $^X, $validator, '--root', $dir, '--noapply', '--check-links' );
    is( $r->{status}, 2,       '--noapply leaves check mode active' );
    is( slurp($p),    $before, '--noapply leaves the link unfixed' );
}

{
    my $dir = tempdir( CLEANUP => 1 );
    write_page( $dir, 'other/index.html', '<p id="part">Section</p>' );
    write_page( $dir, 'index.html',
        '<p id="home"><a href="#home">here</a> '
        . '<a href="https://uhden.dev/other/?lang=en#p%61rt">there</a></p>' );
    my $r = check_links($dir);
    is( $r->{status}, 0, 'same-page and canonical directory fragments' )
      or diag( $r->{stderr} );
    like( report_of($r), qr{other/index[.]html}, 'canonical URL resolved offline' );
    write_page( $dir, 'index.html',
        '<p><a href="#absent">here</a> '
        . '<a href="other/#Part">there</a></p>' );
    $r = check_links($dir);
    is( $r->{status}, 2, 'missing and case-mismatched fragments fail' );
    like( report_of($r), qr{#absent.*missing fragment}, 'missing fragment' );
    like( report_of($r), qr{#Part.*missing fragment}, 'case matters' );
    write_page( $dir, 'index.html',
        '<p><a href="other/index.html/">wrong slash</a></p>' );
    $r = check_links($dir);
    is( $r->{status}, 2, 'a regular file cannot act as a directory' );
}

# Keep SiteLinks' real address and redirect checks. Override only its DNS
# lookup in the fixture's Perl process and isolate the curl stub in PATH.
{
    my $dir = fixture( 'scripts/OfflineDNS.pm' => <<'PERL' );
package OfflineDNS;
use strict;
use warnings;
use SiteLinks ();
no warnings 'redefine';
sub SiteLinks::getaddrinfo { die 'Unexpected system resolver call' }
sub SiteLinks::addresses {
    my ($host) = @_;
    die "Unexpected lookup: $host" unless $host eq 'example.org'
      || $host eq 'handbook.uhden.dev';
    return '1.1.1.1';
}
1;
PERL
    write_page( $dir, 'index.html',
        '<p><a href="https://example.org/404">removed</a> '
        . '<a href="https://example.org/401">login required</a> '
        . '<a href="https://example.org/403">forbidden</a> '
        . '<a href="https://example.org/429">restricted</a> '
        . '<a href="https://example.org/503">unavailable</a> '
        . '<a href="https://example.org/timeout">timeout</a> '
        . '<a href="https://example.org/blocked">unsafe redirect</a> '
        . '<a href="http://example.org/guide">guide</a> '
        . '<a href="http://example.onion/">onion</a> '
        . '<a href="http://example.i2p/">i2p</a> '
        . '<a href="simplex:/contact#/test">invite</a> '
        . '<a href="https://handbook.uhden.dev/other">another site</a> '
        . '<a href="https://example.org/301#first">first</a> '
        . '<a href="https://example.org/301#keep">moved</a></p>' );
    spew( "$dir/curl", <<'SH' );
#!/bin/sh
for arg do url=$arg; done
printf '%s\n' "$url" >> "$CURL_LOG" || exit 1
case "$url" in
    https://handbook.uhden.dev/other) printf '200\t' ;;
    https://example.org/guide/|*/new\?private=token) printf '200\t' ;;
    http://example.org/guide) printf '308\thttps://example.org/guide/' ;;
    */301) printf '301\thttps://example.org/new?private=token' ;;
    */blocked) printf '302\thttps://service.local/' ;;
    */timeout) exit 28 ;;
    */401|*/403|*/404|*/429|*/503) printf '%s\t' "${url##*/}" ;;
    *) exit 1 ;;
esac
SH
    chmod 0755, "$dir/curl" or die "chmod: $!";
    # No fallback to a real curl, even on a noexec temporary filesystem.
    symlink $tidy, "$dir/tidy" or die "symlink: $!";
    local %ENV = %ENV;
    delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};
    $ENV{PATH} = $dir;
    $ENV{CURL_LOG} = "$dir/calls";
    spew( "$dir/calls", q{} );
    my @command = ( $^X, "-I$dir/scripts", '-MOfflineDNS',
        "$dir/scripts/validate-website.pl", '--root', $dir,
        '--check-links-external', '--verbose' );
    my $before = slurp("$dir/index.html");
    my $r = run( @command, '--apply' );
    is( $r->{status}, 2, 'unresolved external references fail the check' )
      or diag( $r->{stdout} . $r->{stderr} );
    my $report = report_of($r);
    like( $report, qr/^broken .*http=404/m, 'missing' );
    like( $report, qr/^restricted .*http=401/m, 'login required' );
    like( $report, qr/^restricted .*http=403/m, 'forbidden' );
    like( $report, qr/^restricted .*http=429/m, 'rate limited' );
    like( $report, qr/^temporary .*http=503/m, 'server failure' );
    like( $report, qr/^unverified .*curl=28/m, 'transfer failed' );
    like( $report, qr/^unverified .*blocked by link policy/m, 'unsafe hop refused' );
    like( $report, qr{^redirect .*guide .*HTTPS upgrade or trailing slash}m,
        'report a source-derived redirect without applying it' );
    unlike( $report . $r->{stdout} . $r->{stderr}, qr/private=token/,
        'omit redirect queries even in verbose mode' );
    unlike( $report, qr{example[.](?:onion|i2p)|simplex:},
        'skip private networks and native invitations' );
    like( $report, qr{^ok .*https://handbook[.]uhden[.]dev/other .*http=200}m,
        'only the personal site host is local' );
    like( $report, qr/^redirect .*#keep.*example[.]org\/new/m,
        'redirect reported with original fragment' );
    is( slurp("$dir/index.html"), $before, 'no guessed external replacements' );

    my $calls = slurp("$dir/calls");
    my @expected = qw(
        https://example.org/404 https://example.org/401 https://example.org/403
        https://example.org/429 https://example.org/503 https://example.org/timeout
        https://example.org/blocked http://example.org/guide https://example.org/guide/
        https://handbook.uhden.dev/other https://example.org/301
        https://example.org/new?private=token
    );
    my @actual = split /\n/, $calls;
    is_deeply( [ sort @actual ], [ sort @expected ],
        'one request per hop, shared across fragments, no archive lookups' );

    $ENV{HTTPS_PROXY} = 'configured';
    $r = run( @command, '--check' );
    is( $r->{status}, 2, 'proxy policy blocks verification' );
    like( report_of($r), qr/^unverified .*blocked by link policy/m,
        'blocked connections are unverified' );
    is( slurp("$dir/calls"), $calls, 'no transfers through or around the proxy' );

    write_page( $dir, 'index.html', '<p><a href="missing.html">x</a></p>' );
    $r = run( @command, '--check' );
    is( $r->{status}, 2, 'external flag alone still checks internal links' );
    like( report_of($r), qr/missing\.html/, 'report names the broken link' );
}

# --- a missing root is a tooling error, not success -----------------
{
    my $dir = tempdir( CLEANUP => 1 );
    my $r   = run( $^X, $validator, '--root', "$dir/missing", '--check' );
    is( $r->{status}, 1, 'missing root exits 1' );
}

# --- help bypasses formatting and tool discovery ---------------------
{
    my $dir = tempdir( CLEANUP => 1 );
    my $r = run( $^X, $validator, '--root', "$dir/missing", '--help' );
    is( $r->{status}, 0, 'help exits before opening the root' );
    like( $r->{stdout}, qr/--noapply/, 'help describes read-only mode' );
    like( $r->{stdout}, qr/^  jq\s+JSON/m, 'help lists the JSON checker' );
}

# --- stray arguments must not trigger the default formatter ----------
{
    my $dir = tempdir( CLEANUP => 1 );
    my $p = write_page( $dir, 'index.html', '<p><a href="a">a</a></p>' );
    write_page( $dir, 'a.html', '<p>page</p>' );
    my $before = slurp($p);
    my $r = run( $^X, $validator, '--root', $dir, '--check-links', 'extra' );
    is( $r->{status}, 1, 'unexpected argument is a usage error' );
    is( slurp($p), $before, 'no repairs on a usage error' );
}

done_testing();
