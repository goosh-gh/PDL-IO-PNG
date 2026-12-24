#!/usr/bin/env perl
# Types of 8 and 16 bits in both directions, and the options of the writers.
# The files are read back here from the PNG specification, not with libpng.
use strict;
use warnings;
use Test::More;
use PDL;
use PDL::IO::PNG qw(rpng rpnga wpng png_encode);
use File::Temp qw(tempdir);
use Compress::Zlib ();

my $f = tempdir(CLEANUP => 1) . '/t.png';
my ($W, $H) = (41, 29);

sub slurp { open my $h, '<:raw', $f or die "$f: $!"; local $/; my $d = <$h>; $d }

# PNG bytes -> (samples [C,W,H], bit depth, filter types used); all five filters
sub spec_decode {
    my ($png) = @_;
    my ($pos, $idat, @ihdr) = (8, '');
    while ($pos < length $png) {
        my ($len, $type) = unpack 'N a4', substr($png, $pos, 8);
        my $data = substr($png, $pos + 8, $len);
        die "CRC\n" if unpack('N', substr($png, $pos + 8 + $len, 4)) != Compress::Zlib::crc32($type . $data);
        @ihdr = unpack 'N N C C', $data if $type eq 'IHDR';
        $idat .= $data if $type eq 'IDAT';
        $pos += 12 + $len;
    }
    my ($w, $h, $depth, $ct) = @ihdr;
    my $c   = $ct == 2 ? 3 : $ct == 6 ? 4 : die "colour type $ct\n";
    my $bpp = $c * $depth / 8;
    my $rb  = $w * $bpp;
    my @raw = unpack 'C*', Compress::Zlib::uncompress($idat);
    die "size\n" if @raw != $h * ($rb + 1);
    my (@out, %used);
    my @up = (0) x $rb;
    for my $y (0 .. $h - 1) {
        my $ft = shift @raw;
        $used{$ft}++;
        my @r = splice @raw, 0, $rb;
        for my $i (0 .. $rb - 1) {
            my $l = $i >= $bpp ? $r[$i - $bpp] : 0;
            my $u = $up[$i];
            my $ul = $i >= $bpp ? $up[$i - $bpp] : 0;
            my $p = $ft == 0 ? 0 : $ft == 1 ? $l : $ft == 2 ? $u : $ft == 3 ? int(($l + $u) / 2) : do {
                my $e = $l + $u - $ul;
                my ($pa, $pb, $pc) = (abs($e - $l), abs($e - $u), abs($e - $ul));
                $pa <= $pb && $pa <= $pc ? $l : $pb <= $pc ? $u : $ul;
            };
            $r[$i] = ($r[$i] + $p) & 255;
        }
        push @out, @r;
        @up = @r;
    }
    @out = unpack 'n*', pack 'C*', @out if $depth == 16;
    return (pdl(long, \@out)->reshape($c, $w, $h), $depth, join ',', sort keys %used);
}

my ($c, $x, $y) = map { $_->($W, $H) }
    sub { xvals(long, 4, @_) }, sub { yvals(long, 4, @_) }, sub { zvals(long, 4, @_) };
my $l16  = ($c * 9973 + $x * 1543 + $y * 2111 + $x * $y * 37 + 3) % 65536;
my $us4  = $l16->ushort;
my $by4  = ($l16 / 256)->floor->byte;
my $us   = $us4->slice('0:2')->copy;
my $by   = $by4->slice('0:2')->copy;

subtest 'wpng byte and ushort: written as they are' => sub {
    for ([$by, 8, byte], [$us, 16, ushort]) {
        my ($img, $bits, $type) = @$_;
        wpng($img, $f);
        my ($d, $depth) = spec_decode(slurp());
        is($depth, $bits, "$type: $bits bits");
        ok(all($d == $img), "$type: samples");
        ok(all(rpng($f, type => $type) == $img), "$type: read back with rpng");
        wpng($img->slice(':,:,-1:0'), $f);
        ok(all(rpng($f, type => $type) == $img->slice(':,:,-1:0')), "$type: slice");
    }
};

subtest 'wpng float, depth => 16' => sub {
    wpng($us->double / 65535, $f, depth => 16);
    my ($d, $depth) = spec_decode(slurp());
    is($depth, 16, '16 bits');
    ok(all($d == $us), 'double: samples');
    wpng(($us->double / 65535)->float, $f, depth => 16);
    ok(all(rpng($f, type => ushort) == $us), 'float: samples');
    wpng(rpng($f), $f, depth => 16);
    ok(all(rpng($f, type => ushort) == $us), 'float from rpng: samples');
    wpng(pdl(float, -1, 0, 0.5, 1, 2, 'inf', '-inf', 'nan', 0.25)->reshape(3, 3, 1), $f, depth => 16);
    is_deeply([rpng($f, type => 'ushort')->list], [0, 0, 32768, 65535, 65535, 65535, 0, 0, 16384],
              'clamped, NaN is written as 0');
    wpng($us->double / 65535, $f);
    is((spec_decode(slurp()))[1], 8, 'without depth: 8 bits');
};

subtest 'every level of 16 bits' => sub {
    my $all = sequence(long, 65536)->ushort->dummy(0, 3)->copy->reshape(3, 256, 256);
    wpng($all, $f);
    ok(all(rpng($f, type => ushort) == $all), 'ushort -> file -> ushort');
    wpng(rpng($f), $f, depth => 16);
    ok(all(rpng($f, type => ushort) == $all), 'float -> file -> ushort');
    ok(all(rpng($f, type => byte) == ($all->double / 257 + 0.5)->floor), 'to byte: rounded, not cut');
};

subtest 'png_encode ushort' => sub {
    my ($d, $depth) = spec_decode(png_encode($us4));
    is($depth, 16, '16 bits');
    ok(all($d == $us4), 'RGBA');
    ($d) = spec_decode(png_encode($us4, alpha => 0));
    ok($d->dim(0) == 3 && all($d == $us), 'alpha => 0');
    my $bgra = $us4->dice_axis(0, pdl(long, 2, 1, 0, 3))->copy;
    ($d) = spec_decode(png_encode($bgra, bgr => 1));
    ok(all($d == $us4), 'bgr => 1');
    ($d) = spec_decode(png_encode($bgra, bgr => 1, alpha => 0));
    ok(all($d == $us), 'bgr => 1, alpha => 0');
};

subtest 'filter and level' => sub {
    my %type = (none => '0', sub => '1', up => '2', avg => '3', paeth => '4');
    for my $filter (qw(none sub up avg paeth all)) {
        for my $img ($by, $us) {
            my $t = $img->type;
            my ($d, undef, $used) = spec_decode(png_encode($img, filter => $filter));
            ok(all($d == $img), "png_encode, $t, $filter: samples");
            # libpng may replace the filter of the first row, which has no row above
            my %used = map { $_ => 1 } split /,/, $used;
            ok($used{$type{$filter}}, "png_encode, $t, $filter: used ($used)") if $filter ne 'all';
            wpng($img, $f, filter => $filter, level => 6);
            ok(all(rpng($f, type => $t) == $img), "wpng, $t, $filter, level 6: samples");
        }
    }
    my $ramp = (yvals(long, 3, 200, 200) + zvals(long, 3, 200, 200) * 3)->byte;
    cmp_ok(length png_encode($ramp, filter => 'sub'), '<', length png_encode($ramp),
           'a gradient is smaller with filter => sub');
    wpng($by, $f, level => 0);
    my $l0 = -s $f;
    wpng($by, $f, level => 9);
    cmp_ok(-s $f, '<', $l0, 'wpng: level 9 smaller than level 0');
};

subtest 'errors' => sub {
    wpng($by, $f);
    my %bad = (
        'type => long'         => [sub { rpng($f, type => long) },             qr/^rpng: type must be/],
        'unknown read option'  => [sub { rpnga($f, typ => byte) },             qr/^rpnga: unknown option/],
        'odd options'          => [sub { rpng($f, 'byte') },                   qr/^rpng: options must be/],
        'no file name'         => [sub { rpng() },                             qr/^rpng: no file name/],
        'long image'           => [sub { wpng($by->long, $f) },                qr/^wpng: cannot tell the range of type long/],
        'byte, depth 16'       => [sub { wpng($by, $f, depth => 16) },         qr/^wpng: type byte is written with 8/],
        'depth 12'             => [sub { wpng($by->float, $f, depth => 12) },  qr/^wpng: depth must be/],
        'wpng filter'          => [sub { wpng($by, $f, filter => 'x') },       qr/^wpng: filter must be/],
        'wpng level'           => [sub { wpng($by, $f, level => 10) },         qr/^wpng: level must be/],
        'wpng, no ndarray'     => [sub { wpng(1, $f) },                        qr/^wpng: input must be/],
        'png_encode filter'    => [sub { png_encode($by, filter => 'none ') }, qr/^png_encode: filter must be/],
    );
    for my $name (sort keys %bad) {
        eval { $bad{$name}[0]->() };
        like($@, $bad{$name}[1], $name);
        like($@, qr/\Q${\__FILE__}\E line/, "$name: reported at the caller");
    }
};

done_testing();
