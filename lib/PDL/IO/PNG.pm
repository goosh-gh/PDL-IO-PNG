package PDL::IO::PNG;

use strict;
use warnings;
use PDL::Core;
use Exporter 'import';
use Carp ();

our $VERSION   = '0.02';
our @EXPORT    = ();
our @EXPORT_OK = qw(rpng wpng rpnga png_encode);

# Load the XS compiled code
require XSLoader;
XSLoader::load('PDL::IO::PNG', $VERSION);

my %PNG_ENCODE_OPT = map { $_ => 1 } qw(bgr alpha level);

sub png_encode {
    my ($img, %opt) = @_;
    my @bad = grep { !$PNG_ENCODE_OPT{$_} } sort keys %opt;
    Carp::croak("png_encode: unknown option(s): @bad") if @bad;
    Carp::croak("png_encode: input must be a PDL ndarray")
        unless ref($img) && eval { $img->isa('PDL') };
    my $C = $img->getndims >= 1 ? $img->dim(0) : 0;
    my $bgr   = $opt{bgr}   ? 1 : 0;
    my $alpha = defined $opt{alpha} ? ($opt{alpha} ? 1 : 0)
                                    : ($C == 4 ? 1 : 0);
    my $level = defined $opt{level} ? $opt{level} : 1;
    Carp::croak("png_encode: level must be an integer 0..9, got '$level'")
        unless $level =~ /\A[0-9]\z/;
    my $png = eval { _png_encode($img, $bgr, $alpha, $level) };
    if (!defined $png) {
        (my $msg = $@) =~ s/ at \S+ line \d+\.?\n\z//;   # report at caller
        Carp::croak($msg);
    }
    return $png;
}

=head1 NAME

PDL::IO::PNG - read and write PNG images with libpng

=head1 SYNOPSIS

    use PDL;
    use PDL::IO::PNG qw(rpng rpnga wpng png_encode);

    my $img = rpng('photo.png');           # float [3, W, H], 0..1, row 0 at the top
    my (undef, $W, $H) = $img->dims;
    my $red = $img->slice('(0)');          # [W, H]

    wpng($img, 'output.png');

    my $rgba  = rpnga('drawing.png');      # float [4, W, H]
    my $alpha = $rgba->slice('(3)');

    my $png = png_encode($bytes);          # byte [3 or 4, W, H] -> PNG in memory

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

=head2 Files that can be read

All colour types and bit depths of the PNG specification, interlaced or not:
grey of 1, 2, 4, 8 and 16 bits, palette, RGB, and grey and RGB with alpha.
Every one of them becomes RGB (C<rpng>) or RGBA (C<rpnga>). 16-bit samples
are read with all their 16 bits. Gamma and colour profile chunks are ignored.

=head1 FUNCTIONS

=head2 rpng

    my $img = rpng($filename);

Read a PNG file into a new float ndarray C<[3, W, H]> with values 0..1. An
alpha channel, or transparency given by a C<tRNS> chunk, is dropped; the
colours are not blended with a background.

Dies if the file cannot be opened, is not a PNG file or is damaged.

=head2 rpnga

    my $img = rpnga($filename);

The same with the alpha channel: float C<[4, W, H]>. Alpha is 1 everywhere
if the file has no transparency. Useful for images that hold their
information in the alpha channel, such as transparent drawings where RGB is
0 throughout.

=head2 wpng

    wpng($img, $filename);

Write an ndarray C<[3, W, H]> to an 8-bit RGB file. The input can be of any
type and can be a slice; its values are taken as 0..1. Values outside are
clamped, and NaN is written as 0. (So a byte image with values 0..255 would come
out white: give it to L</png_encode>, or divide it by 255.)

The file is written with zlib compression level 1 and without row filters,
which is fast. Images with smooth gradients, such as photographs, come out
larger than with the defaults of libpng.

Dies on error, also if the disk is full.

=head2 png_encode

    my $png = png_encode($bytes, %opt);

Encode a byte ndarray of dims C<[C, W, H]> (C = 3 or 4, row 0 at the top)
and return the PNG file contents as a Perl scalar. The byte values are
written as they are. Nothing is written to disk. The input is not modified; slices are accepted.

Options:

=over 4

=item C<bgr =E<gt> 1>

The input channel order is B, G, R(, A). This matches the memory layout
of a Cairo C<argb32> image surface on little-endian machines. Default 0
(R, G, B(, A)).

=item C<alpha =E<gt> 0|1>

For 4-channel input: 1 writes RGBA (color type 6), 0 drops the 4th byte
and writes RGB (color type 2). Default 1 for 4-channel input. 3-channel
input is always written as RGB; C<alpha =E<gt> 1> with 3 channels dies.

=item C<level =E<gt> 0..9>

zlib compression level. Default 1, the same as C<wpng>. Rows are written
with filter type None.

=back

The channel values are written as they are. Cairo surfaces store
premultiplied alpha; for a fully opaque surface the values are the same
either way.

    # Cairo argb32 surface -> PNG bytes (stride must be 4*W)
    my $p = zeros(byte, 4, $W, $H);
    ${ $p->get_dataref } = $surface->get_data;
    $p->upd_data;
    my $png = png_encode($p, bgr => 1, alpha => 0);

Dies if the input is not a byte ndarray with 3 dims, if C is not 3 or 4,
on an unknown option, or if C<level> is outside 0..9.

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
