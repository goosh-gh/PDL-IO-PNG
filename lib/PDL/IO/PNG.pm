package PDL::IO::PNG;

use strict;
use warnings;
use PDL::Core;
use Exporter 'import';
use Carp ();

our $VERSION   = '0.03';
our @EXPORT    = ();
our @EXPORT_OK = qw(rpng wpng rpnga png_encode);

# Load the XS compiled code
require XSLoader;
XSLoader::load('PDL::IO::PNG', $VERSION);

# in the order of pdl_png_filter in pdl_png.c
my @FILTER = qw(none sub up avg paeth all);
my %FILTER = map { $FILTER[$_] => $_ } 0 .. $#FILTER;

my %READ_TYPE = map { $_->[0] => $_->[1]->enum }
    [float => PDL::float()], [byte => PDL::byte()], [ushort => PDL::ushort()];

sub rpng  { _read_png('rpng',  3, @_) }
sub rpnga { _read_png('rpnga', 4, @_) }

sub _read_png {
    my ($fn, $nc, $file, @opt) = @_;
    my $opt  = _options($fn, [qw(type)], @opt);
    Carp::croak("$fn: no file name given") if !defined $file;
    my $type = $opt->{type} // 'float';        # a name or a PDL::Type
    Carp::croak("$fn: type must be float, byte or ushort, got '$type'")
        if !exists $READ_TYPE{"$type"};
    return _report(sub { _read($fn, $file, $nc, $READ_TYPE{"$type"}) });
}

sub wpng {
    my ($img, $file, @opt) = @_;
    my $opt = _options('wpng', [qw(depth level filter)], @opt);
    _is_ndarray('wpng', $img);
    Carp::croak("wpng: no file name given") if !defined $file;
    my $type  = $img->type;
    my $given = $type eq 'byte' ? 8 : $type eq 'ushort' ? 16 : undef;
    Carp::croak("wpng: cannot tell the range of type $type: convert to byte (0..255), "
              . "ushort (0..65535) or float (0..1)")
        if !$given && $type !~ /\A(?:float|double|ldouble)\z/;
    my $depth = $opt->{depth} // $given // 8;
    Carp::croak("wpng: depth must be 8 or 16, got '$depth'") if $depth !~ /\A(?:8|16)\z/;
    Carp::croak("wpng: type $type is written with $given bits, not $depth")
        if $given && $depth != $given;
    _report(sub { _write($img, $file, $depth, _level_filter('wpng', $opt)) });
    return;
}

sub png_encode {
    my ($img, @opt) = @_;
    my $opt = _options('png_encode', [qw(bgr alpha level filter)], @opt);
    _is_ndarray('png_encode', $img);
    my $C     = $img->getndims >= 1 ? $img->dim(0) : 0;
    my $alpha = defined $opt->{alpha} ? $opt->{alpha} : $C == 4;
    my @lf    = _level_filter('png_encode', $opt);
    return _report(sub { _encode($img, $opt->{bgr} ? 1 : 0, $alpha ? 1 : 0, @lf) });
}

sub _options {
    my ($fn, $known, @opt) = @_;
    Carp::croak("$fn: options must be name => value pairs") if @opt % 2;
    my %opt = @opt;
    my %ok  = map { $_ => 1 } @$known;
    my @bad = grep { !$ok{$_} } sort keys %opt;
    Carp::croak("$fn: unknown option(s): @bad") if @bad;
    return \%opt;
}

sub _is_ndarray {
    my ($fn, $img) = @_;
    Carp::croak("$fn: input must be a PDL ndarray")
        unless ref($img) && eval { $img->isa('PDL') };
}

sub _level_filter {
    my ($fn, $opt) = @_;
    my $level  = $opt->{level}  // 1;
    my $filter = $opt->{filter} // 'none';
    Carp::croak("$fn: level must be an integer 0..9, got '$level'") unless $level =~ /\A[0-9]\z/;
    Carp::croak("$fn: filter must be one of @FILTER, got '$filter'") if !exists $FILTER{$filter};
    return ($level, $FILTER{$filter});
}

# run the C part and report its errors at the line of the caller
sub _report {
    my ($code) = @_;
    my $r;
    return $r if eval { $r = $code->(); 1 };
    (my $msg = $@) =~ s/ at \S+ line \d+\.?\n.*\z//s;
    Carp::croak($msg);
}

=head1 NAME

PDL::IO::PNG - read and write PNG images with libpng

=head1 SYNOPSIS

    use PDL;
    use PDL::IO::PNG qw(rpng rpnga wpng png_encode);

    my $img = rpng('photo.png');                  # float [3, W, H], 0..1, row 0 at the top
    my (undef, $W, $H) = $img->dims;
    my $red = $img->slice('(0)');                 # [W, H]
    wpng($img, 'output.png');

    my $b = rpng('photo.png', type => byte);      # 0..255
    wpng($b, 'output.png', filter => 'up');

    my $u = rpng('scan16.png', type => ushort);   # 0..65535
    wpng($u, 'copy16.png');                       # 16 bits

    my $rgba  = rpnga('drawing.png');             # float [4, W, H]
    my $alpha = $rgba->slice('(3)');

    my $png = png_encode($b);                     # PNG in memory

=head1 DESCRIPTION

C<PDL::IO::PNG> reads and writes PNG files by calling C<libpng> directly.
C<libpng> is the only library it needs.

Nothing is exported by default.

=head2 Axes

The dims are C<[C, W, H]>, as in L<PDL::IO::Pic>: C<dim(0)> is the channel
(R, G, B and, where there is one, alpha), C<dim(1)> the width and C<dim(2)>
the height. Row 0 is the B<top> of the image, the order in which PNG stores
the rows. (C<rpic> of L<PDL::IO::Pic> has row 0 at the bottom;
C<< $img->slice(':,:,-1:0') >> converts one into the other.)

    $img->at($c, $x, $y)                   # $y counts from the top

=head2 Types and values

The type of an ndarray says what its values mean, in both directions:

    type      black .. white    file written by wpng
    byte      0 .. 255          8 bits
    ushort    0 .. 65535        16 bits
    float     0 .. 1            8 bits, or 16 with depth => 16
    double    0 .. 1            as float

=head2 Files that can be read

All colour types and bit depths of the PNG specification, interlaced or not:
grey of 1, 2, 4, 8 and 16 bits, palette, RGB, and grey and RGB with alpha.
Every one of them becomes RGB (C<rpng>) or RGBA (C<rpnga>). Gamma and colour
profile chunks are ignored.

=head1 FUNCTIONS

=head2 rpng

=for ref

Read a PNG file as RGB: [3, W, H], float 0..1, byte or ushort.

    my $img = rpng($filename);
    my $img = rpng($filename, type => byte);

Read a PNG file into a new ndarray C<[3, W, H]>. An alpha channel, or
transparency given by a C<tRNS> chunk, is dropped; the colours are not
blended with a background.

C<type> is C<float> (default), C<byte> or C<ushort>, as a PDL type or as a
string. Float holds the 256 levels of an 8-bit file and the 65536 levels of
a 16-bit file. Byte takes a quarter of the memory of float; a 16-bit file is
rounded to 8 bits. Ushort is exact for both: the values of an 8-bit file are
multiplied by 257, so that 255 becomes 65535.

Dies if the file cannot be opened, is not a PNG file or is damaged.

=head2 rpnga

=for ref

Read a PNG file as RGBA: [4, W, H], float 0..1, byte or ushort.

    my $img = rpnga($filename);
    my $img = rpnga($filename, type => byte);

The same with the alpha channel: C<[4, W, H]>. Alpha is at its maximum
everywhere if the file has no transparency. Useful for images that hold their
information in the alpha channel, such as transparent drawings where RGB is
0 throughout.

=head2 wpng

=for ref

Write an image [3, W, H] to a PNG file of 8 or 16 bits.

    wpng($img, $filename, %opt);

Write an ndarray C<[3, W, H]> to an RGB file. Slices are accepted. Byte and
ushort are written as they are; float and double are taken as 0..1, clamped,
and NaN is written as 0. Other types are refused, because their range is not
known: convert them first.

Options:

=over 4

=item C<depth =E<gt> 8|16>

Bits per sample for float and double input. Default 8.

=item C<level =E<gt> 0..9>

zlib compression level. Default 1, which is fast.

=item C<filter =E<gt> $name>

Row filter: C<none> (default), C<sub>, C<up>, C<avg>, C<paeth>, or C<all>, with
which libpng chooses one for each row. The filter changes the size of the
file, never the pixels. Plots and drawings are fastest, and usually smallest,
with C<none>. Photographs and smooth gradients become smaller with one of the
others; C<all> is the slowest.

=back

Dies on error, also if the disk is full.

=head2 png_encode

=for ref

Encode a byte or ushort image to PNG in memory.

    my $png = png_encode($img, %opt);

Encode a byte or ushort ndarray C<[C, W, H]> (C = 3 or 4, row 0 at the top)
and return the contents of the PNG file as a Perl scalar. Byte gives a file
of 8 bits, ushort of 16. Nothing is written to disk. The input is not
modified; slices are accepted.

Options are C<level> and C<filter>, as for L</wpng>, and:

=over 4

=item C<bgr =E<gt> 1>

The input channel order is B, G, R(, A). This matches the memory layout
of a Cairo C<argb32> image surface on little-endian machines. Default 0
(R, G, B(, A)).

=item C<alpha =E<gt> 0|1>

For 4-channel input: 1 writes RGBA (color type 6), 0 drops the 4th channel
and writes RGB (color type 2). Default 1 for 4-channel input. 3-channel
input is always written as RGB; C<alpha =E<gt> 1> with 3 channels dies.

=back

The channel values are written as they are. Cairo surfaces store
premultiplied alpha; for a fully opaque surface the values are the same
either way.

    # Cairo argb32 surface -> PNG bytes (stride must be 4*W)
    my $p = zeros(byte, 4, $W, $H);
    ${ $p->get_dataref } = $surface->get_data;
    $p->upd_data;
    my $png = png_encode($p, bgr => 1, alpha => 0);

=head1 SEE ALSO

L<PDL::IO::Pic> (many formats, through the netpbm programs),
L<PDL::IO::GD> (PNG, JPEG and GIF, and drawing, through libgd),
L<PDL::IO::Image> (many formats, through FreeImage)

=head1 AUTHOR

goosh_cpan E<lt>goosh@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by goosh_cpan.

This is free software; you can redistribute it and/or modify it under the same terms as the
Perl 5 programming language system itself. See the file F<LICENSE>.

=cut

1;
