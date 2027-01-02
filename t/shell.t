#!/usr/bin/perl
# Exercise the media helpers in private directories with stub converters.

use strict;
use warnings;

use Carp qw(croak);
use FindBin;
use lib "$FindBin::Bin/lib";
use Test::More;
use TestSite   qw(script run run_input slurp spew);
use File::Spec;
use File::Temp qw(tempdir);

my $sh    = -x '/bin/sh' ? '/bin/sh' : 'sh';
my $audio = script('html2ogg.sh');
my $image = script('svg2png.sh');
my @tool_dirs = map { File::Spec->rel2abs($_) } File::Spec->path();

sub stub_path {
    my (%files) = @_;
    my $bin = File::Spec->rel2abs( tempdir( CLEANUP => 1 ) );
    # Only expose base utilities. A missing or nonexecutable converter
    # stub must never fall back to an installed media program.
    for my $name (qw(cat find grep ln mkdir mktemp mv perl rm rmdir sed sh)) {
        next if exists $files{$name};
        my ($exe) = grep { -f $_ && -x $_ }
          map { File::Spec->catfile( $_, $name ) } @tool_dirs;
        defined $exe or croak "Missing base utility: $name";
        symlink $exe, "$bin/$name" or croak "symlink $name: $!";
    }
    for my $name ( keys %files ) {
        spew( "$bin/$name", "#!/bin/sh\nset -eu\n" . $files{$name} );
        chmod 0755, "$bin/$name" or croak "chmod $name: $!";
    }
    return $bin;
}

sub entries {
    my ($dir) = @_;
    opendir my $dh, $dir or croak "opendir $dir: $!";
    my @names = sort grep { $_ ne q{.} && $_ ne q{..} } readdir $dh;
    closedir $dh or croak "closedir $dir: $!";
    return \@names;
}

# Change directory only in the child so relative names stay in the fixture.
sub run_in {
    my ( $dir, $input, @args ) = @_;
    return run_input( $input, $sh, '-c', 'cd "$1" || exit 1; shift; exec "$@"',
        'sh', $dir, $sh, @args );
}

my $pandoc = <<'SH';
[ "$#" -eq 4 ] && [ "$1" = -t ] && [ "$2" = plain ] || exit 2
[ "$3" = --wrap=none ] && [ -f "$4" ] || exit 2
case $4 in /*|./*) ;; *) exit 2 ;; esac
echo 'some text'
SH

my $espeak = <<'SH';
while [ "$#" -gt 0 ]; do
    case $1 in
    -v) shift; voice=$1 ;;
    -w) shift; out=$1 ;;
    esac
    shift
done
printf '%s\n' "$voice" > "$out"
cat >> "$out"
SH

my $ffmpeg = <<'SH';
while [ "$#" -gt 1 ]; do
    if [ "$1" = -i ]; then shift; input=$1; fi
    shift
done
cat "$input" > "$1"
SH

my $rsvg = <<'SH';
for arg in "$@"; do
    case $arg in
    --width=*) width=${arg#--width=} ;;
    --output=*) out=${arg#--output=} ;;
    --format=png) ;;
    -*) exit 2 ;;
    *) input=$arg ;;
    esac
done
[ -f "$input" ] || exit 3
printf '%s\n' "$width" > "$out"
SH

my %voices = ( pandoc => $pandoc, 'espeak-ng' => $espeak, ffmpeg => $ffmpeg );

# html2ogg.sh
{
    local $ENV{PATH} = stub_path(%voices);
    my $dir = tempdir( CLEANUP => 1 );
    local $ENV{TMPDIR} = tempdir( CLEANUP => 1 );
    spew( "$dir/a.htm", '<p>hi</p>' );
    my $r = run_input( "2\n", $sh, $audio, '--', "$dir/a.htm" );
    is( $r->{status}, 0, 'English audio succeeds for an HTM file' )
      or diag( $r->{stderr} );
    is( slurp("$dir/a.ogg"), "en-gb\nsome text\n", 'English voice selected' );
    is_deeply( entries( $ENV{TMPDIR} ), [], 'private workspace cleaned up' );
}

# Keep the option-like input intact and publish by replacing the directory
# entry. A second name for the old recording must still refer to its old data.
{
    my $literal = <<'SH';
[ "$4" = "./-chapter one.html" ] || exit 3
SH
    local $ENV{PATH} = stub_path( %voices, pandoc => $pandoc . $literal );
    my $dir = tempdir( CLEANUP => 1 );
    spew( "$dir/-chapter one.html", '<p>hi</p>' );
    spew( "$dir/-chapter one.ogg",  'old' );
    link "$dir/-chapter one.ogg", "$dir/prior.ogg" or croak "link: $!";
    my $r = run_in( $dir, "1\n", $audio, '-chapter one.html' );
    is( $r->{status}, 0, 'option-like input is a single local path' )
      or diag( $r->{stderr} );
    like( $r->{stdout}, qr/\[OK\]/sm, 'reports success' );
    is( slurp("$dir/-chapter one.ogg"), "es-es\nsome text\n",
        'a complete Spanish recording replaces the previous one' );
    is( slurp("$dir/prior.ogg"), 'old', 'other hard links retain old data' );
    is_deeply( entries($dir),
        [ '-chapter one.html', '-chapter one.ogg', 'prior.ogg' ],
        'no temporary output left beside the recording' );
}

{
    local $ENV{PATH} = stub_path(%voices);
    my $dir = tempdir( CLEANUP => 1 );
    spew( "$dir/chapter.html", '<p>text</p>' );
    spew( "$dir/prior.ogg", 'prior' );
    symlink 'prior.ogg', "$dir/chapter.ogg" or croak "symlink: $!";
    my $r = run_input( "2\n", $sh, $audio, "$dir/chapter.html" );
    isnt( $r->{status}, 0, 'rejects a link to a regular recording' );
    ok( -l "$dir/chapter.ogg", 'preserves the link itself' );
    is( slurp("$dir/prior.ogg"), 'prior', 'the prior recording is intact' );
}

{
    local $ENV{PATH} = stub_path( %voices, pandoc => "exit 2\n" );
    my $dir = tempdir( CLEANUP => 1 );
    local $ENV{TMPDIR} = tempdir( CLEANUP => 1 );
    spew( "$dir/b.html", '<p>x</p>' );
    my $r = run_input( "1\n", $sh, $audio, "$dir/b.html" );
    isnt( $r->{status}, 0, 'pandoc failure aborts a first recording' );
    ok( !-e "$dir/b.ogg", 'no new output produced on failure' );
    is_deeply( entries( $ENV{TMPDIR} ), [], 'failure removes workspace' );
}

for my $case (
    [ pandoc      => "exit 2\n",           'pandoc failure' ],
    [ pandoc      => "echo '  '\n",        'blank text' ],
    [ 'espeak-ng' => $espeak . "exit 2\n", 'speech synthesis failure' ],
    [ 'espeak-ng' => "exit 0\n",           'missing speech recording' ],
    [ ffmpeg      => "exit 2\n",           'encoder failure' ],
    [ ffmpeg      => $ffmpeg . "exit 2\n", 'partial encoding' ],
    [ ffmpeg      => "exit 0\n",           'missing recording' ],
    [ perl        => "exit 2\n",           'publisher failure' ],
  )
{
    my ( $tool, $stub, $label ) = @{$case};
    local $ENV{PATH} = stub_path( %voices, $tool => $stub );
    my $dir = tempdir( CLEANUP => 1 );
    local $ENV{TMPDIR} = tempdir( CLEANUP => 1 );
    spew( "$dir/b.html", '<p>x</p>' );
    spew( "$dir/b.ogg",  'original' );
    my $r = run_input( "1\n", $sh, $audio, "$dir/b.html" );
    isnt( $r->{status}, 0, "$label aborts conversion" );
    is( slurp("$dir/b.ogg"), 'original', "$label preserves prior audio" );
    is_deeply( entries($dir), [qw(b.html b.ogg)], "$label cleans up" );
    is_deeply( entries( $ENV{TMPDIR} ), [], "$label removes workspace" );
}

{
    local $ENV{PATH} = stub_path(%voices);
    my $dir = tempdir( CLEANUP => 1 );
    spew( "$dir/c.html", '<p>x</p>' );
    spew( "$dir/keep", 'unrelated' );
    local $ENV{TMP_WAV} = "$dir/keep";
    my $r = run_input( "9\n", $sh, $audio, "$dir/c.html" );
    isnt( $r->{status}, 0, 'invalid language rejected' );
    like( $r->{stderr}, qr/Invalid option/sm, 'language error reported' );
    is( slurp("$dir/keep"), 'unrelated', 'ignores inherited temporary paths' );
    for my $args ( [], ["$dir/keep"], [ "$dir/c.html", "$dir/keep" ] ) {
        $r = run_input( "1\n", $sh, $audio, @{$args} );
        isnt( $r->{status}, 0, 'requires one HTML input' );
    }
    is_deeply( entries($dir), [qw(c.html keep)], 'no audio on invalid input' );
}

# A destination can change while the converter runs. Keep a directory
# that appears there empty and discard the staged file.
{
    my $dir = tempdir( CLEANUP => 1 );
    spew( "$dir/article.html", '<p>hi</p>' );
    spew( "$dir/icon.svg", "<svg/>\n" );
    my $make_dir = 'mkdir "$TEST_OUTPUT_DIR"' . "\n";
    local $ENV{PATH} = stub_path(
        %voices,
        ffmpeg         => $ffmpeg . $make_dir,
        'rsvg-convert' => $rsvg . $make_dir,
    );
    for my $case (
        [ 'article.ogg', "1\n", $audio, "$dir/article.html" ],
        [ 'icon.png', undef, $image, "$dir/icon.svg" ],
        [ 'icon.png', undef, $image, '--replace', "$dir/icon.svg" ],
      )
    {
        my ( $name, $input, @args ) = @{$case};
        local $ENV{TEST_OUTPUT_DIR} = "$dir/$name";
        my $r = run_input( $input, $sh, @args );
        isnt( $r->{status}, 0, "rejects a new directory at $name" );
        like( $r->{stderr}, qr/Unsafe output path/, 'rechecks before export' );
        is_deeply( entries("$dir/$name"), [], 'no nested file created' );
        rmdir "$dir/$name" or croak "rmdir $name: $!";
    }
    is_deeply( entries($dir), [qw(article.html icon.svg)], 'staging removed' );
}

# svg2png.sh
{
    local $ENV{PATH} = stub_path( 'rsvg-convert' => $rsvg );
    my $dir = tempdir( CLEANUP => 1 );
    mkdir "$dir/-icons" or croak "mkdir: $!";
    mkdir "$dir/images" or croak "mkdir: $!";
    spew( "$dir/images/logo.svg", "<svg/>\n" );
    spew( "$dir/-icons/my icon.svg", "  <!-- svg2png: width=80 -->\n<svg/>\n" );
    spew( "$dir/a\nb.svg",           "<svg/>\n" );
    spew( "$dir/diagram.svg",        "<!-- svg2png: skip -->\n<svg/>\n" );

    my $r = run_in( $dir, undef, $image );
    is( $r->{status}, 0, 'default scan succeeds' ) or diag $r->{stderr};
    is( slurp("$dir/images/logo.png"), "1000\n", 'logo matches Open Graph size' );
    $r = run_in( "$dir/images", undef, $image, '--replace', 'logo.svg' );
    is( $r->{status}, 0, 'refresh logo from the artwork directory' );
    is( slurp("$dir/images/logo.png"), "1000\n", 'replacement preserves logo width' );
    is( slurp("$dir/-icons/my icon.png"), "80\n", 'nested icon width' );
    is( slurp("$dir/a\nb.png"), "500\n", 'default width, newline in name' );
    ok( !-e "$dir/diagram.png", 'SVG-only drawing skipped on scans' );

    spew( "$dir/-icons/my icon.png", 'keep' );
    $r = run_in( $dir, undef, $image, '-icons' );
    is( $r->{status}, 0, 'directory starting with a dash' );
    like( $r->{stdout}, qr/Skipping \(already exists\)/sm, 'existing skipped' );
    is( slurp("$dir/-icons/my icon.png"), 'keep', 'scan leaves PNG intact' );

    $r = run_in( $dir, undef, $image, '--replace', '-icons/my icon.svg' );
    is( $r->{status}, 0, 'replace one icon by explicit path' );
    is( slurp("$dir/-icons/my icon.png"), "80\n", 'replacement honors width' );
    $r = run( $sh, $image, "$dir/diagram.svg" );
    is( $r->{status}, 0, 'explicit path overrides scan exclusion' );
    is( slurp("$dir/diagram.png"), "500\n", 'explicit output created' );
}

{
    local $ENV{PATH} = stub_path( 'rsvg-convert' => $rsvg );
    my $dir = tempdir( CLEANUP => 1 );
    spew( "$dir/a.svg", "<svg/>\n" );
    spew( "$dir/a.png", 'keep' );
    for my $args (
        [ "$dir/missing" ], [ "$dir/a.png" ], [ '--replace' ],
        [ '--replace', $dir ], [ "$dir/a.svg", $dir ],
      )
    {
        my $r = run_in( $dir, undef, $image, @{$args} );
        isnt( $r->{status}, 0, 'rejects invalid SVG arguments' );
    }
    is( slurp("$dir/a.png"), 'keep', 'no bulk replacement' );
    for my $width (qw(0 -5 1px)) {
        spew( "$dir/b.svg", "<!-- svg2png: width=$width -->\n<svg/>\n" );
        my $r = run( $sh, $image, "$dir/b.svg" );
        isnt( $r->{status}, 0, "rejects width $width" );
    }
    ok( !-e "$dir/b.png", 'invalid widths do not create output' );
}

{
    local $ENV{PATH} = stub_path( 'rsvg-convert' => $rsvg . "exit 2\n" );
    my $dir = tempdir( CLEANUP => 1 );
    spew( "$dir/a.svg", "<svg/>\n" );
    my $r = run( $sh, $image, $dir );
    isnt( $r->{status}, 0, 'directory scan reports a converter failure' );
    is_deeply( entries($dir), ['a.svg'], 'partial output discarded' );

    spew( "$dir/a.png", 'original' );
    $r = run( $sh, $image, '--replace', "$dir/a.svg" );
    isnt( $r->{status}, 0, 'replacement failed' );
    is( slurp("$dir/a.png"), 'original', 'prior PNG preserved' );
    is_deeply( entries($dir), [qw(a.png a.svg)], 'replacement cleaned up' );

    local $ENV{PATH} = stub_path( 'rsvg-convert' => $rsvg, find => "exit 1\n" );
    $r = run( $sh, $image, $dir );
    isnt( $r->{status}, 0, 'directory traversal errors propagate' );
}

{
    my $dir = tempdir( CLEANUP => 1 );
    spew( "$dir/a.svg", "<svg/>\n" );
    local $ENV{PATH} = stub_path( 'rsvg-convert' => "exit 0\n" );
    my $r = run( $sh, $image, "$dir/a.svg" );
    isnt( $r->{status}, 0, 'a successful exit needs an actual image' );
    is_deeply( entries($dir), ['a.svg'], 'no empty preview left behind' );

    my $writer = $rsvg . <<'SH';
printf other > "${input%.svg}.png"
SH
    local $ENV{PATH} = stub_path( 'rsvg-convert' => $writer );
    $r = run( $sh, $image, "$dir/a.svg" );
    isnt( $r->{status}, 0, 'reports a concurrent writer' );
    is( slurp("$dir/a.png"), 'other', 'preserves a concurrent export' );
    is_deeply( entries($dir), [qw(a.png a.svg)], 'no staged PNG left' );
}

SKIP: {
    my $dir = tempdir( CLEANUP => 1 );
    local $ENV{PATH} = stub_path( %voices, 'rsvg-convert' => $rsvg );
    spew( "$dir/a.svg",  "<svg/>\n" );
    spew( "$dir/b.html", '<p>hi</p>' );
    symlink( "$dir/missing", "$dir/a.png" )
      && symlink( "$dir/missing", "$dir/b.ogg" )
      or skip 'symlinks unavailable', 4;
    isnt( run( $sh, $image, '--replace', "$dir/a.svg" )->{status},
        0, 'refuses a symlink at the PNG destination' );
    isnt( run_input( "1\n", $sh, $audio, "$dir/b.html" )->{status},
        0, 'refuses a symlink at the OGG destination' );
    ok( -l "$dir/a.png" && -l "$dir/b.ogg", 'symlinks untouched' );
    ok( !-e "$dir/missing", 'no file created through either link' );
}

{
    my $dir = tempdir( CLEANUP => 1 );
    spew( "$dir/d.html", '<p>x</p>' );
    local $ENV{PATH} = stub_path();
    my @paths = File::Spec->path();
    is( scalar @paths, 1, 'no host PATH fallback' );
    for my $case (
        [ 'pandoc', $audio, "$dir/d.html" ],
        [ 'rsvg-convert', $image, $dir ],
      )
    {
        my ( $missing, @args ) = @{$case};
        my $r = run( $sh, @args );
        isnt( $r->{status}, 0, "missing $missing fails" );
        like( $r->{stderr}, qr/\Q$missing\E is not installed/,
            'missing converter reported' );
    }
}

done_testing();
