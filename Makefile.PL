use strict;
use warnings;
use ExtUtils::MakeMaker;
use ExtUtils::CBuilder;
use File::Spec;
use File::Temp qw(tempdir);
use Text::ParseWords qw(shellwords);
use PDL::Core::Dev;

# --- libpng: pkg-config first, then the default search paths ---
my $null = File::Spec->devnull;
my ($png_cflags, $png_libs);
for my $try (map([$_, scalar `pkg-config --cflags $_ 2>$null`, scalar `pkg-config --libs $_ 2>$null`],
                 qw(libpng libpng16)),
             ['-lpng', '', '-lpng -lz']) {
    my ($name, $cflags, $libs) = @$try;
    for ($cflags, $libs) { $_ = '' if !defined; s/\s+\z// }
    next if !length $libs || !have_libpng($cflags, $libs);
    ($png_cflags, $png_libs) = ($cflags, $libs);
    print "libpng found ($name): $cflags $libs\n";
    last;
}

if (!defined $png_libs) {
    # no Makefile and status 0, so that CPAN testers do not count it as a failure
    warn <<'EOT';
libpng (the library and png.h) was not found. Install it and run Makefile.PL again:
  MacPorts:       sudo port install libpng
  Homebrew:       brew install libpng
  Debian/Ubuntu:  sudo apt install libpng-dev
  Fedora:         sudo dnf install libpng-devel
If it is in an unusual place, add the directory of libpng.pc to PKG_CONFIG_PATH.
EOT
    exit 0;
}

# compile and link a small program
sub have_libpng {
    my ($cflags, $libs) = @_;
    my $dir = tempdir(CLEANUP => 1);
    my $src = File::Spec->catfile($dir, 'try.c');
    open my $fh, '>', $src or die "$src: $!";
    print $fh "#include <png.h>\n",
        "int main(void) { return png_access_version_number() == 0; }\n";
    close $fh or die "$src: $!";
    my $cb = ExtUtils::CBuilder->new(quiet => 1);
    open my $olderr, '>&', \*STDERR or die $!;
    open STDERR, '>', $null or die $!;
    my $ok = eval {
        my $obj = $cb->compile(source => $src, extra_compiler_flags => [shellwords $cflags]);
        $cb->link_executable(objects => $obj, extra_linker_flags => [shellwords $libs]);
        1;
    };
    open STDERR, '>&', $olderr or die $!;
    return $ok;
}

# register the functions for help and apropos of the PDL shell (PDL 2.105 or later)
{
    package MY;
    sub postamble { PDL::Core::Dev->can('pdldoc_add') ? PDL::Core::Dev::pdldoc_add() : '' }
}

WriteMakefile(
    NAME             => 'PDL::IO::PNG',
    AUTHOR           => 'goosh_cpan <goosh@cpan.org>',
    VERSION_FROM     => 'lib/PDL/IO/PNG.pm',
    ABSTRACT_FROM    => 'lib/PDL/IO/PNG.pm',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.016',

    TYPEMAPS => [&PDL_TYPEMAP],
    INC      => PDL_INCLUDE() . " $png_cflags",
    LIBS     => [$png_libs],
    C        => ['pdl_png.c'],
    XS       => { 'PNG.xs' => 'PNG.c' },
    H        => ['pdl_png.h'],
    OBJECT   => 'PNG$(OBJ_EXT) pdl_png$(OBJ_EXT)',

    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => 0,
        'ExtUtils::CBuilder'  => 0,
        'PDL'                 => '2.085',
    },
    PREREQ_PM => {
        'PDL' => '2.085',
    },
    TEST_REQUIRES => {
        'Test::More'     => '0.96',
        'Compress::Zlib' => 0,
        'File::Temp'     => 0,
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/goosh-gh/PDL-IO-PNG.git',
                web  => 'https://github.com/goosh-gh/PDL-IO-PNG',
            },
            bugtracker => { web => 'https://github.com/goosh-gh/PDL-IO-PNG/issues' },
        },
    },
    clean => { FILES => 'PDL-IO-PNG-*' },
);
