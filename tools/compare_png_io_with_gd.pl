#!/usr/bin/env perl
# compare_png_io_with_gd.pl - PDL::IO::PNG against PDL::IO::GD and PDL::IO::Pic
#
# Times reading and writing of the same RGB images, and checks what each
# module returns for 16-bit, alpha, grey and tRNS files. PDL::IO::GD and
# netpbm (for rpic) are used only if they are installed.
#
#   perl -Mblib tools/compare_png_io_with_gd.pl                 # images made here
#   perl -Mblib tools/compare_png_io_with_gd.pl a.png b.png     # your own RGB files
#   REPEAT=50 perl -Mblib tools/compare_png_io_with_gd.pl       # default 30
use strict;
use warnings;
use PDL;
use PDL::IO::PNG qw(rpng rpnga wpng png_encode);
use Compress::Zlib ();
use Config;
use File::Temp qw(tempdir);
use Time::HiRes qw(time);

my $N   = $ENV{REPEAT} || 30;
my $dir = tempdir(CLEANUP => 1);
my $GD  = eval { require PDL::IO::GD; 1 };
my $PIC = eval { require PDL::IO::Pic; 1 } && grep { -x "$_/pngtopnm" } split /:/, $ENV{PATH};

printf "perl %vd, %s, PDL %s, PDL::IO::PNG %s, PDL::IO::GD %s, zlib of Compress::Zlib %s\n",
    $^V, $Config{archname}, $PDL::VERSION, $PDL::IO::PNG::VERSION,
    $GD ? (eval { PDL::IO::GD->VERSION } // 'installed') : 'not installed', Compress::Zlib::zlib_version();

# ------------------------------------------------------------------ #
sub median_ms {
    my ($code) = @_;
    $code->();
    my @t = map { my $t0 = time; $code->(); (time - $t0) * 1000 } 1 .. $N;
    return (sort { $a <=> $b } @t)[@t / 2];
}

sub chunk {
    my ($type, $data) = @_;
    return pack('N', length $data) . $type . $data . pack('N', Compress::Zlib::crc32($type . $data));
}

# byte string of rows (filter 0) -> PNG file
sub raw_png {
    my ($file, $w, $h, $depth, $ct, $anc, $rows) = @_;
    open my $fh, '>:raw', $file or die "$file: $!";
    print $fh "\x89PNG\r\n\x1a\n", chunk('IHDR', pack 'N N C5', $w, $h, $depth, $ct, 0, 0, 0),
        $anc, chunk('IDAT', Compress::Zlib::compress($rows)), chunk('IEND', '');
    close $fh or die "$file: $!";
}

# ------------------------------------------------------------------ #
# Speed
# ------------------------------------------------------------------ #
my @files = @ARGV;
if (!@files) {
    my $n = 1000;
    set_autopthread_targ(0);
    my $noise = (random(3, $n, $n) * 256)->byte;
    my $x = yvals(3, $n, $n) / $n; my $y = zvals(3, $n, $n) / $n;
    my $smooth = ((0.5 + 0.25 * sin(7 * $x + 3 * $y) + 0.2 * cos(5 * $y * $x + xvals(3, $n, $n)))
                  * 255 + random(3, $n, $n) * 3)->byte;
    my $plot = ones(byte, 3, $n, $n) * 255;
    my $col  = sequence(long, $n);
    for my $k (0 .. 18) {
        my $row = (25 + $k * 50 + 15 * sin($col / (5 + $k)) + 4 * random($n))->long;
        $plot->slice('(0)')->index2d($col, $row) .= (20 * $k) % 255;
        $plot->slice('(1)')->index2d($col, $row) .= 60;
        $plot->slice('(2)')->index2d($col, $row) .= 200 - 8 * $k;
    }
    for (['noise', $noise], ['smooth', $smooth], ['plot', $plot->byte]) {
        my $f = "$dir/$_->[0].png";
        open my $fh, '>:raw', $f or die "$f: $!";
        print $fh png_encode($_->[1], level => 6);
        close $fh;
        push @files, $f;
    }
}

for my $f (@files) {
    my $img = rpng($f);
    my (undef, $W, $H) = $img->dims;
    (my $label = $f) =~ s{.*/}{};
    my $bytes = ($img * 255 + 0.5)->byte;
    my $gbyte = $bytes->mv(0, 2)->copy;          # [W,H,3], the layout of PDL::IO::GD
    printf "\n%s (%d x %d, %d kB), median of %d, ms\n", $label, $W, $H, (-s $f) / 1024, $N;

    my @row = (['read; float [3,W,H] 0..1 unless noted', 'PDL::IO::PNG rpng', sub { rpng($f) }]);
    push @row, ['', 'PDL::IO::PNG rpng, type => byte', sub { rpng($f, type => 'byte') }];
    push @row, ['', 'PDL::IO::GD to_pdl, * 1/255, as [W,H,3]',
                sub { my $x = PDL::IO::GD->new({ filename => $f })->to_pdl->float; $x *= float(1 / 255); $x }],
               ['', '  the same, copied to [3,W,H]',
                sub { my $x = PDL::IO::GD->new({ filename => $f })->to_pdl->float; $x *= float(1 / 255);
                      $x->mv(2, 0)->copy }],
               ['', 'PDL::IO::GD to_pdl [W,H,3], byte',
                sub { PDL::IO::GD->new({ filename => $f })->to_pdl->make_physical }],
               ['', 'PDL::IO::GD to_rpic [3,W,H], byte',
                sub { PDL::IO::GD->new({ filename => $f })->to_rpic->make_physical }] if $GD;
    push @row, ['', 'PDL::IO::Pic rpic [3,W,H]', sub { PDL::IO::Pic::rpic($f) }] if $PIC;

    my $o = "$dir/out.png";
    my %size;
    my $file = sub { my ($name, $code) = @_; [$name, sub { $code->(); $size{$name} = -s $o }] };
    my $mem  = sub { my ($name, $code) = @_; [$name, sub { $size{$name} = length $code->() }] };
    push @row, ['write file, from float [3,W,H] 0..1',
                @{ $file->('PDL::IO::PNG wpng (level 1)', sub { wpng($img, $o) }) }];
    push @row, ['encode in memory, from byte [3,W,H]',
                @{ $mem->('PDL::IO::PNG png_encode (level 1)', sub { png_encode($bytes) }) }],
               ['', @{ $mem->('PDL::IO::PNG png_encode, level 6', sub { png_encode($bytes, level => 6) }) }],
               map { my $filter = $_;
                     ['', @{ $mem->("PDL::IO::PNG png_encode, filter $filter",
                                    sub { png_encode($bytes, filter => $filter) }) }] }
                   qw(sub up avg paeth all);
    push @row, ['write or encode, from byte [W,H,3]',
                @{ $file->('PDL::IO::GD write_true_png_ex, level 1',
                           sub { PDL::IO::GD::write_true_png_ex($gbyte, $o, 1) }) }],
               ['', @{ $file->('PDL::IO::GD write_true_png', sub { PDL::IO::GD::write_true_png($gbyte, $o) }) }],
               ['', @{ $mem->('PDL::IO::GD get_Png_data',
                              sub { PDL::IO::GD->new({ pdl => $gbyte })->get_Png_data }) }] if $GD;

    for (@row) {
        my ($what, $name, $code) = @$_;
        print "  $what\n" if $what;
        my $ms = eval { median_ms($code) };
        printf "    %-40s %8s%s\n", $name, defined $ms ? sprintf('%.2f', $ms) : 'failed',
            $size{$name} ? sprintf('  %7d kB', $size{$name} / 1024) : '';
        print "      $@" if !defined $ms;
    }

    # the timings compare the same pixels
    if ($GD) {
        my $g = PDL::IO::GD->new({ filename => $f })->to_pdl;
        printf "  pixels of rpng and PDL::IO::GD to_pdl: %s\n",
            $g->ndims == 3 && ($g->long - $gbyte->long)->abs->max->sclr == 0 ? 'identical' : 'DIFFERENT';
    }
}

# ------------------------------------------------------------------ #
# What comes back for files that are not plain 8-bit RGB
# ------------------------------------------------------------------ #
print "\nFiles that are not 8-bit RGB\n";
my %f = map { $_ => "$dir/$_.png" } qw(rgb16 rgba grey trns);
raw_png($f{rgb16}, 256, 256, 16, 2, '',
    join '', map { my $y = $_; "\0" . pack 'n*', map { ($y * 256 + $_) x 3 } 0 .. 255 } 0 .. 255);
raw_png($f{rgba}, 256, 1, 8, 6, '', "\0" . pack 'C*', map { (10, 20, 30, $_) } 0 .. 255);
raw_png($f{grey}, 256, 1, 8, 0, '', "\0" . pack 'C*', 0 .. 255);
raw_png($f{trns}, 2, 1, 8, 2, chunk('tRNS', pack 'n3', 1, 2, 3), "\0" . pack 'C*', 1, 2, 3, 4, 5, 6);

my $levels = sub { my $p = shift; $p->flat->uniq->nelem };
my $show   = sub {
    my ($label, $code) = @_;
    my $r = eval { $code->() };
    ($r = "died: $@") =~ s/\n.*//s if !defined $r;
    printf "  %-52s %s\n", $label, $r;
};
$show->('16-bit RGB, 65536 levels: rpng', sub { $levels->(rpng($f{rgb16})) . ' levels' });
$show->('  wpng of ushort, read again', sub {
    wpng(rpng($f{rgb16}, type => 'ushort'), "$dir/again.png");
    $levels->(rpng("$dir/again.png", type => 'ushort')) . ' levels' });
$show->('  PDL::IO::GD to_pdl', sub { $levels->(PDL::IO::GD->new($f{rgb16})->to_pdl) . ' levels' }) if $GD;
$show->('RGBA, 256 alpha values: rpnga', sub { $levels->(rpnga($f{rgba})->slice('(3)')) . ' alpha values' });
$show->('  PDL::IO::GD to_pdl', sub { 'dims [' . join(',', PDL::IO::GD->new($f{rgba})->to_pdl->dims) . ']' }) if $GD;
$show->('8-bit grey: rpng', sub { 'dims [' . join(',', rpng($f{grey})->dims) . ']' });
$show->('  PDL::IO::GD to_pdl', sub { 'dims [' . join(',', PDL::IO::GD->new($f{grey})->to_pdl->dims) . ']' }) if $GD;
$show->('  PDL::IO::GD read_true_png', sub { 'dims [' . join(',', PDL::IO::GD::read_true_png($f{grey})->dims) . ']' }) if $GD;
$show->('RGB with tRNS: rpnga, alpha', sub { join ' ', rpnga($f{trns})->slice('(3)')->list });
