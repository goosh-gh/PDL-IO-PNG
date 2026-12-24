# PDL::IO::PNG

Read and write PNG images as PDL ndarrays, by calling libpng directly.

```perl
use PDL;
use PDL::IO::PNG qw(rpng rpnga wpng png_encode);

my $img = rpng('photo.png');           # float [3, W, H], 0..1, row 0 at the top
my (undef, $W, $H) = $img->dims;
wpng($img, 'output.png');

my $rgba  = rpnga('drawing.png');      # float [4, W, H]
my $alpha = $rgba->slice('(3)');       # [W, H]
my $mask  = $alpha > 0.5;

my $png = png_encode($bytes);          # byte [3 or 4, W, H] -> PNG in memory
```

## Installation

libpng and its headers are needed: `sudo port install libpng` (MacPorts),
`brew install libpng` (Homebrew), `sudo apt install libpng-dev` (Debian, Ubuntu).

```bash
perl Makefile.PL
make
make test
make install
```

## Axes

The dims are `[C, W, H]`: `dim(0)` is the channel, `dim(1)` the width, `dim(2)` the height.
Row 0 is the top of the image. `rpic` of PDL::IO::Pic has the same dims with row 0 at the
bottom; `$img->slice(':,:,-1:0')` converts one into the other.

## Functions

### rpng, rpnga

`rpng` returns float `[3, W, H]` (RGB), `rpnga` float `[4, W, H]` (RGBA), values 0..1.

All colour types and bit depths of the PNG specification are read, interlaced or not: grey
of 1, 2, 4, 8 and 16 bits, palette, RGB, and grey and RGB with alpha. 16-bit samples keep
all their 16 bits. `rpng` drops alpha and the transparency of a `tRNS` chunk; `rpnga`
returns it, or 1 if there is none.

If `rpng` returns only zeros, the drawing may be in the alpha channel: use `rpnga`.

### wpng

Writes `[3, W, H]` of any type, values 0..1, as 8-bit RGB. Values outside are clamped and
NaN is written as 0. The file is written with zlib level 1 and without row filters.

### png_encode

Encode a byte ndarray `[C, W, H]` (C = 3 or 4, row 0 at the top) to PNG and
return the file contents as a Perl scalar. No temporary file is used.

```perl
my $png = png_encode($bytes);                                  # RGB or RGBA
my $png = png_encode($bgra, bgr => 1, alpha => 0, level => 1); # Cairo argb32
```

| Option | Meaning | Default |
|--------|---------|---------|
| `bgr => 1` | input order is B, G, R(, A) (Cairo `argb32` memory layout on little-endian) | 0 |
| `alpha => 0` | 4-channel input: drop the 4th byte and write RGB | 1 for 4 channels |
| `level => 0..9` | zlib compression level (filter type None) | 1 |

Channel values are written as they are (Cairo's premultiplied values are the
same as unpremultiplied ones when the surface is fully opaque).

Encoding a 1100×850 Cairo `argb32` surface (19 waveform panels) to an RGB
PNG (median of 40, including copying the surface into a byte ndarray, which
takes 0.06 ms on macOS and 2.9 ms on Linux):

| Path | macOS arm64 (Apple M5 Pro), perl 5.40, PDL 2.104 | Linux x86_64, perl 5.38, PDL 2.085, libpng 1.6.43 |
|------|------|------|
| `->slice('2:0:-1')->float / 255`, `wpng` to a temp file, read back | 7.8 ms | 58.9 ms |
| `png_encode($p, bgr => 1, alpha => 0)` (level 1) | 4.0 ms | 7.9 ms |
| `png_encode($p, bgr => 1, alpha => 0, level => 0)` | 1.9 ms | 4.2 ms |

## Compared with PDL::IO::GD

[PDL::IO::GD](https://metacpan.org/pod/PDL::IO::GD) also reads and writes PNG. It also
handles JPEG and GIF, and draws. For PNG files the two differ in this:

| | PDL::IO::PNG | PDL::IO::GD 2.103 |
|---|---|---|
| C library | libpng | libgd |
| RGB image | float `[3,W,H]`, 0..1 | byte `[W,H,3]` (`to_pdl`) or `[3,W,H]` with row 0 at the bottom (`to_rpic`) |
| grey and palette files | converted to RGB | `[W,H]` (palette indices) |
| 16-bit files | 65536 levels | 256 levels |
| alpha as an ndarray | `rpnga`, `png_encode` | no |
| PNG in memory | encoding | encoding and decoding |

1000 x 1000 RGB, median of 30, ms (Linux x86_64, 2 cores, perl 5.38, PDL 2.106, libpng 1.6.43,
libgd 2.3.3). "plot" is 19 lines on white, "smooth" a gradient with a little noise:

| | plot | smooth |
|---|---|---|
| read: `rpng` (float) | 7.0 | 23.1 |
| read: PDL::IO::GD `to_pdl` (byte) | 6.3 | 23.9 |
| read: PDL::IO::GD `to_pdl`, then float 0..1 | 15.4 | 30.9 |
| encode in memory: `png_encode`, level 1 | 2.2 | 61.3 |
| write: PDL::IO::GD `write_true_png_ex`, level 1 | 39.1 | 94.4 |

The smooth image is 2071 kB from `png_encode` and about 1130 kB from PDL::IO::GD, because
PDL::IO::PNG does not use row filters.

`tools/compare_png_io_with_gd.pl` makes these measurements and the checks of the first table.

## License

Copyright (c) 2026 by goosh_cpan. This is free software; you can redistribute it and/or
modify it under the same terms as the Perl 5 programming language system itself. See LICENSE.
