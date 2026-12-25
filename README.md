# PDL::IO::PNG

Read and write PNG images as PDL ndarrays, by calling libpng directly.

```perl
use PDL;
use PDL::IO::PNG qw(rpng rpnga wpng png_encode);

my $img = rpng('photo.png');                  # float [3, W, H], 0..1, row 0 at the top
my (undef, $W, $H) = $img->dims;
wpng($img, 'output.png');

my $b = rpng('photo.png', type => byte);      # 0..255
wpng($b, 'output.png', filter => 'up');       # smaller files for photographs

my $u = rpng('scan16.png', type => ushort);   # 0..65535
wpng($u, 'copy16.png');                       # 16 bits

my $rgba  = rpnga('drawing.png');             # float [4, W, H]
my $alpha = $rgba->slice('(3)');              # [W, H]

my $png = png_encode($b);                     # PNG in memory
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

## Types and values

The type of an ndarray says what its values mean, in both directions:

| type | black .. white | file written by `wpng` |
|---|---|---|
| `byte` | 0 .. 255 | 8 bits |
| `ushort` | 0 .. 65535 | 16 bits |
| `float`, `double` | 0 .. 1 | 8 bits, or 16 with `depth => 16` |

## Functions

### rpng, rpnga

`rpng($file, type => ...)` returns `[3, W, H]` (RGB), `rpnga` `[4, W, H]` (RGBA). `type` is
`float` (default), `byte` or `ushort`.

All colour types and bit depths of the PNG specification are read, interlaced or not: grey
of 1, 2, 4, 8 and 16 bits, palette, RGB, and grey and RGB with alpha. Float and ushort hold
all 65536 levels of a 16-bit file; byte rounds them to 8 bits. `rpng` drops alpha and the
transparency of a `tRNS` chunk; `rpnga` returns it, or its maximum if there is none.

If `rpng` returns only zeros, the drawing may be in the alpha channel: use `rpnga`.

### wpng

`wpng($img, $file, %opt)` writes `[3, W, H]` as RGB. Float values outside 0..1 are clamped and
NaN is written as 0. Types other than the four in the table are refused.

### png_encode

`png_encode($img, %opt)` returns the PNG file as a Perl scalar. The input is byte or ushort,
`[3, W, H]` or `[4, W, H]`. No temporary file is used.

```perl
my $png = png_encode($bgra, bgr => 1, alpha => 0);    # Cairo argb32 surface -> RGB
```

### Options of the writers

| Option | Meaning | Default |
|--------|---------|---------|
| `level => 0..9` | zlib compression level | 1 |
| `filter => ...` | row filter: `none`, `sub`, `up`, `avg`, `paeth`, `all` | `none` |
| `depth => 8` or `16` | `wpng`: bits per sample for float and double | 8 |
| `bgr => 1` | `png_encode`: input order is B, G, R(, A) (Cairo `argb32` on little-endian) | 0 |
| `alpha => 0` | `png_encode`: 4-channel input: drop the 4th channel and write RGB | 1 for 4 channels |

Row filters change the size of the file, not the pixels. `png_encode` of 1000 x 1000 RGB at
level 1 (Linux x86_64, libpng 1.6.43), "plot" is 19 lines on white, "smooth" a gradient with a
little noise:

| filter | plot | smooth |
|---|---|---|
| `none` | 3.6 ms, 29 kB | 71.3 ms, 2070 kB |
| `sub` | 6.2 ms, 32 kB | 33.0 ms, 1141 kB |
| `up` | 8.1 ms, 44 kB | 33.3 ms, 1154 kB |
| `avg` | 7.7 ms, 47 kB | 33.1 ms, 1099 kB |
| `paeth` | 16.1 ms, 42 kB | 49.9 ms, 1150 kB |
| `all` | 36.2 ms, 29 kB | 75.6 ms, 1131 kB |

## Compared with PDL::IO::GD

[PDL::IO::GD](https://metacpan.org/pod/PDL::IO::GD) also reads and writes PNG. It also
handles JPEG and GIF, and draws. For PNG files the two differ in this:

| | PDL::IO::PNG | PDL::IO::GD 2.103 |
|---|---|---|
| C library | libpng | libgd |
| RGB image | `[3,W,H]`, float 0..1, byte or ushort | byte `[W,H,3]` (`to_pdl`) or `[3,W,H]` with row 0 at the bottom (`to_rpic`) |
| grey and palette files | converted to RGB | `[W,H]` (palette indices) |
| 16-bit files | reads and writes 65536 levels | reads 256 levels |
| alpha as an ndarray | `rpnga`, `png_encode` | no |
| PNG in memory | encoding | encoding and decoding |

1000 x 1000 RGB, the same two images, median of 30, ms. Linux: x86_64, 2 cores, perl 5.38,
libpng 1.6.43, libgd 2.3.3. macOS: Apple Silicon, perl 5.40. PDL 2.106 on both:

| | Linux plot | Linux smooth | macOS plot | macOS smooth |
|---|---|---|---|---|
| read byte: `rpng`, `type => byte` | 1.7 | 25.8 | 1.6 | 11.6 |
| read byte: PDL::IO::GD `to_pdl` | 7.8 | 25.1 | 2.7 | 12.6 |
| read float 0..1: `rpng` | 7.2 | 25.6 | 1.8 | 11.8 |
| read float 0..1: PDL::IO::GD `to_pdl`, then `float` and `* 1/255` | 15.5 | 35.7 | 3.6 | 13.6 |
| write from byte, in memory: `png_encode`, level 1 | 3.6 | 71.3 | 3.2 | 31.1 |
| the same with `filter => 'up'` | 8.1 | 33.3 | 4.3 | 19.8 |
| write from byte, to a file: PDL::IO::GD `write_true_png_ex`, level 1 | 56.7 | 131.0 | 13.1 | 32.7 |

`tools/compare_png_io_with_gd.pl` makes these measurements and the checks of the first table.

## License

Copyright (c) 2026 by goosh_cpan. This is free software; you can redistribute it and/or
modify it under the same terms as the Perl 5 programming language system itself. See LICENSE.

How Claude is used in this repository: see AI_POLICY.md.
