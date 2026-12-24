#!/usr/bin/env perl
# wpng: inputs that are not plain float ndarrays, and errors that must be reported.
use strict;
use warnings;
use Test::More;
use PDL;
use PDL::IO::PNG qw(rpng rpnga wpng);
use File::Temp qw(tempdir);

my $dir = tempdir(CLEANUP => 1);
my $f   = "$dir/t.png";
my $img = ((xvals(long, 3, 40, 30) * 61 + yvals(long, 3, 40, 30) * 7 + zvals(long, 3, 40, 30) * 13)
           % 256)->float / 255;
$img = $img->float;

sub same { my ($got, $want) = @_; ($got - $want)->abs->max->sclr < 1e-6 }

subtest 'inputs' => sub {
    wpng($img->double, $f);
    ok(same(rpng($f), $img), 'double');

    wpng($img->slice(':,:,-1:0'), $f);
    ok(same(rpng($f), $img->slice(':,:,-1:0')), 'slice, passed without being touched first');

    wpng($img->slice(':,:,-1:0')->double, $f);
    ok(same(rpng($f), $img->slice(':,:,-1:0')), 'double of a slice');

    my $keep = $img->copy;
    wpng($img, $f);
    ok(all($img == $keep), 'input unchanged');
};

subtest 'values outside 0..1' => sub {
    my $v = pdl(float, -1, 0, 0.5, 1, 2, 'inf', '-inf', 'nan', 0.25)->reshape(3, 3, 1);
    wpng($v, $f);
    is_deeply([(rpng($f) * 255 + 0.5)->long->list], [0, 0, 128, 255, 255, 255, 0, 0, 64],
              'clamped, NaN is written as 0');
};

subtest 'errors' => sub {
    my %bad = (
        '2 dims'         => [zeroes(float, 3, 4),       qr/3 dims/],
        '4 dims'         => [zeroes(float, 3, 4, 4, 2), qr/3 dims/],
        '4 channels'     => [zeroes(float, 4, 4, 4),    qr/dim\(0\) must be 3/],
        'empty image'    => [zeroes(float, 3, 0, 4),    qr/0x4/],
    );
    for my $name (sort keys %bad) {
        eval { wpng($bad{$name}[0], $f) };
        like($@, qr/^wpng: .*$bad{$name}[1]/, $name);
    }
    eval { wpng($img, "$dir/none/t.png") };
    like($@, qr/^wpng: cannot open .*none/, 'directory that does not exist');
};

subtest 'full disk' => sub {
    plan skip_all => 'no /dev/full' unless -c '/dev/full' && -w _;
    # small enough to stay in the stdio buffer until the file is closed
    eval { wpng($img->slice(':,0:4,0:4'), '/dev/full') };
    like($@, qr/^wpng: cannot write/, 'error when the file is closed');
    eval { wpng(random(float, 3, 300, 300), '/dev/full') };
    like($@, qr/^wpng: /, 'error while writing');
};

subtest 'damaged files' => sub {
    wpng($img, $f);
    my $png = do { open my $h, '<:raw', $f or die $!; local $/; <$h> };
    my $corrupt = $png;
    substr($corrupt, length($png) / 2, 9) = "\0" x 9;
    my %file = (truncated => substr($png, 0, length($png) / 2), corrupt => $corrupt,
                'not a PNG' => "not a png file\n", empty => '');
    for my $name (sort keys %file) {
        open my $h, '>:raw', "$dir/bad.png" or die $!;
        print $h $file{$name};
        close $h or die $!;
        for ([rpng => \&rpng], [rpnga => \&rpnga]) {
            my ($fn, $code) = @$_;
            eval { $code->("$dir/bad.png") };
            like($@, qr/^$fn: libpng error/, "$fn: $name");
        }
    }
};

done_testing();
