#!/usr/bin/env perl
# Every colour type / bit depth of the PNG specification, with and without
# tRNS, plain and Adam7-interlaced. The files are built here from the
# specification, so the expected pixels do not come from libpng.
use strict;
use warnings;
use Test::More;
use PDL;
use PDL::IO::PNG qw(rpng rpnga);
use File::Temp qw(tempdir);
use Compress::Zlib ();

my $dir = tempdir(CLEANUP => 1);
my ($W, $H) = (37, 23);
my %channels = (0 => 1, 2 => 3, 3 => 1, 4 => 2, 6 => 4);
my @adam7 = ([0,0,8,8], [4,0,8,8], [0,4,4,8], [2,0,4,4], [0,2,2,4], [1,0,2,2], [0,1,1,2]);

sub chunk {
    my ($type, $data) = @_;
    return pack('N', length $data) . $type . $data
         . pack('N', Compress::Zlib::crc32($type . $data));
}

# samples (n,w,h) -> PNG rows, filter type 0
sub rows {
    my ($s, $depth) = @_;
    my ($n, $w, $h) = $s->dims;
    my $out = '';
    for my $y (0 .. $h - 1) {
        my @v = $s->slice(":,:,($y)")->flat->list;
        $out .= "\0" . ($depth == 16 ? pack('n*', @v)
                      : $depth ==  8 ? pack('C*', @v)
                      : pack('B*', join '', map { sprintf "%0${depth}b", $_ } @v));
    }
    return $out;
}

# deterministic samples that use the whole range of the bit depth
sub samples {
    my ($n, $depth) = @_;
    my $c = xvals(longlong, $n, $W, $H);
    my $x = yvals(longlong, $n, $W, $H);
    my $y = zvals(longlong, $n, $W, $H);
    return ($c * 25931 + $x * 12347 + $y * 7919 + $x * $y * 331 + 77) % (2 ** $depth);
}

for my $case ([0,1], [0,2], [0,4], [0,8], [0,16], [2,8], [2,16],
              [3,1], [3,2], [3,4], [3,8], [4,8], [4,16], [6,8], [6,16]) {
    my ($ct, $depth) = @$case;
    my $s   = samples($channels{$ct}, $depth);
    my $max = 2 ** $depth - 1;
    for my $trns ($ct == 0 || $ct == 2 || $ct == 3 ? (0, 1) : (0)) {
        # expected RGBA, on the 0..$full scale
        my $full = $ct == 3 ? 255 : $max;
        my $want = zeroes(double, 4, $W, $H);
        my $anc  = '';
        if ($ct == 3) {
            my @pal   = map { ($_ * 53 + 11) % 256 } 0 .. 3 * ($max + 1) - 1;
            my @alpha = map { $trns && $_ <= $max / 2 ? ($_ * 91 + 5) % 256 : 255 } 0 .. $max;
            $anc = chunk('PLTE', pack 'C*', @pal);
            $anc .= chunk('tRNS', pack 'C*', @alpha[0 .. int($max / 2)]) if $trns;
            my $i = $s->slice('(0)');
            for my $k (0 .. 2) {
                $want->slice("($k)") .= pdl(map $pal[3 * $_ + $k], 0 .. $max)->index($i);
            }
            $want->slice('(3)') .= pdl(@alpha)->index($i);
        }
        else {
            my $grey = $ct == 0 || $ct == 4;
            $want->slice("($_)") .= $s->slice($grey ? '(0)' : "($_)") for 0 .. 2;
            $want->slice('(3)') .= $ct == 4 ? $s->slice('(1)') : $ct == 6 ? $s->slice('(3)') : $full;
            if ($trns) {
                my $key = $s->slice(':,(5),(7)')->sever;      # one colour of the image
                $anc = chunk('tRNS', pack 'n*', $key->list);
                my $hit = ($s == $key->dummy(1)->dummy(2))->andover;
                $want->slice('(3)') .= $full * !$hit;
            }
        }
        for my $adam7 (0, 1) {
            my $raw = $adam7
                ? join '', map { my ($x0, $y0, $dx, $dy) = @$_;
                                 rows($s->slice(":,$x0:-1:$dx,$y0:-1:$dy"), $depth) } @adam7
                : rows($s, $depth);
            my $file = "$dir/t.png";
            open my $fh, '>:raw', $file or die "$file: $!";
            print $fh "\x89PNG\r\n\x1a\n",
                chunk('IHDR', pack 'N N C5', $W, $H, $depth, $ct, 0, 0, $adam7), $anc,
                chunk('IDAT', Compress::Zlib::compress($raw)), chunk('IEND', '');
            close $fh or die "$file: $!";

            my $name = "colour type $ct, $depth bit"
                     . ($trns ? ', tRNS' : '') . ($adam7 ? ', Adam7' : '');
            my $exp = $want / $full;
            for ([rpng => \&rpng, 3], [rpnga => \&rpnga, 4]) {
                my ($fn, $code, $nc) = @$_;
                my $got = $code->($file);
                my $ok = is_deeply([$got->dims], [$nc, $W, $H], "$fn: $name: dims");
                my $d = $ok ? ($got - $exp->slice('0:' . ($nc - 1)))->abs->max->sclr : 'n/a';
                ok($ok && $d < 1e-6, "$fn: $name: pixels") or diag "largest difference: $d";
                # byte and ushort: the same image on the scale of the type
                for (['byte', byte, 255], ['ushort', ushort, 65535]) {
                    my ($tn, $type, $m) = @$_;
                    my $i = $code->($file, type => $type);
                    my $w = ($exp->slice('0:' . ($nc - 1)) * $m + 0.5)->floor;
                    ok($i->type == $type && join(',', $i->dims) eq "$nc,$W,$H" && all($i == $w),
                       "$fn: $name: type => $tn");
                }
                # float keeps all 65536 levels
                ok($ok && all(($got * 65535 + 0.5)->long == $exp->slice('0:' . ($nc - 1)) * 65535),
                   "$fn: $name: 16-bit samples") if $depth == 16;
            }
        }
    }
}

done_testing();
