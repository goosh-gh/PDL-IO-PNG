#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use PDL;
use PDL::IO::PNG qw(rpng wpng);
use File::Temp qw(tempfile);

# ------------------------------------------------------------------ #
# 1. Basic round-trip: write then read                                #
# ------------------------------------------------------------------ #
subtest 'round-trip' => sub {
    my $orig = sequence(3, 6, 4)->float / (3*6*4 - 1);

    my ($fh, $tmpfile) = tempfile(SUFFIX => '.png', UNLINK => 1);
    close $fh;

    wpng($orig, $tmpfile);
    ok(-s $tmpfile > 0, "wpng: file created and non-empty");

    my $back = rpng($tmpfile);
    isa_ok($back, 'PDL', "rpng returns PDL");
    is($back->type, PDL::float(), "rpng returns float32");
    is_deeply([$back->dims], [3, 6, 4], "dims preserved [C,W,H]=[3,6,4]");

    my $diff = abs($back - $orig)->max->sclr;
    ok($diff < 1/255 + 1e-6, "round-trip pixel error < 1/255 (got $diff)");
};

# ------------------------------------------------------------------ #
# 2. Upper-origin check                                               #
# ------------------------------------------------------------------ #
subtest 'upper-origin' => sub {
    my $img = zeros(float, 3, 2, 2);
    # top-left (x=0,y=0): red
    $img->set(0,0,0, 1.0); $img->set(1,0,0, 0.0); $img->set(2,0,0, 0.0);
    # top-right (x=1,y=0): green
    $img->set(0,1,0, 0.0); $img->set(1,1,0, 1.0); $img->set(2,1,0, 0.0);

    my ($fh, $tmpfile) = tempfile(SUFFIX => '.png', UNLINK => 1);
    close $fh;
    wpng($img, $tmpfile);
    my $back = rpng($tmpfile);

    my $r = $back->at(0,0,0);
    my $g = $back->at(1,0,0);
    my $b = $back->at(2,0,0);
    ok($r > 0.9 && $g < 0.1 && $b < 0.1, "top-left pixel is red (r=$r g=$g b=$b)");
    $r = $back->at(0,1,0); $g = $back->at(1,1,0); $b = $back->at(2,1,0);
    ok($r < 0.1 && $g > 0.9 && $b < 0.1, "top-right pixel is green");
};

# ------------------------------------------------------------------ #
# 3. Error handling                                                   #
# ------------------------------------------------------------------ #
subtest 'error handling' => sub {
    eval { rpng('/nonexistent/file.png') };
    like($@, qr/cannot open/, "rpng dies on missing file");

    my ($fh, $tmpfile) = tempfile(SUFFIX => '.png', UNLINK => 1);
    print $fh "not a png file\n";
    close $fh;
    eval { rpng($tmpfile) };
    ok($@, "rpng dies on corrupt file");

    my ($fh2, $tmp2) = tempfile(SUFFIX => '.png', UNLINK => 1);
    close $fh2;
    my $bad = zeros(float, 4, 10, 10);
    eval { wpng($bad, $tmp2) };
    like($@, qr/must/, "wpng dies on wrong channel count");
};

done_testing();
