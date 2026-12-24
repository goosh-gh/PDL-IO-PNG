/*
 * pdl_png.c - libpng bindings for PDL
 *
 * The functions here do not croak: they return a pdl_error, after releasing
 * what they hold, and PNG.xs passes it to PDL->barf_if_error.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <setjmp.h>
#include <errno.h>
#include <png.h>

#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "pdl.h"
#include "pdlcore.h"
#include "pdl_png.h"

/* ------------------------------------------------------------------ */
/* Everything that has to be released, and the libpng error state.     */
/* It lives in the caller of the function that calls setjmp, so its    */
/* members are well defined after a longjmp.                           */
/* ------------------------------------------------------------------ */
typedef struct {
    jmp_buf        jmpbuf;
    char           msg[256];
    FILE          *fp;
    png_structp    png;
    png_infop      info;
    png_bytep     *rows;
    unsigned char *buf;
} PngIO;

static void png_error_fn(png_structp png, png_const_charp msg) {
    PngIO *io = (PngIO *)png_get_error_ptr(png);
    strncpy(io->msg, msg, sizeof(io->msg) - 1);
    io->msg[sizeof(io->msg) - 1] = '\0';
    longjmp(io->jmpbuf, 1);
}

static void png_warn_fn(png_structp png, png_const_charp msg) {
    (void)png; (void)msg;
}

/* ------------------------------------------------------------------ */
/* Reading                                                             */
/* ------------------------------------------------------------------ */

static int little_endian(void) {
    const unsigned short one = 1;
    return *(const unsigned char *)&one;
}

/* Read the header and choose the transforms: nc (3 or 4) channels, and
   *depth bits: want (8 or 16), or if want is 0 what the file has */
static int read_header(PngIO *io, int nc, int want, png_uint_32 *W, png_uint_32 *H, int *depth) {
    if (setjmp(io->jmpbuf)) return 0;

    png_init_io(io->png, io->fp);
    png_read_info(io->png, io->info);
    *W = png_get_image_width(io->png, io->info);
    *H = png_get_image_height(io->png, io->info);

    /* palette -> RGB, grey of 1/2/4 bits -> 8 bits, tRNS -> alpha */
    png_set_expand(io->png);
    if (want == 16)
        png_set_expand_16(io->png);       /* v -> v * 257 */
    else if (want == 8)
        png_set_scale_16(io->png);        /* v -> v / 257, rounded */
    png_set_gray_to_rgb(io->png);
    if (nc == 3)
        png_set_strip_alpha(io->png);     /* also drops the alpha made from tRNS */
    else
        png_set_add_alpha(io->png, 0xffff, PNG_FILLER_AFTER);  /* only if there is none */
    if (little_endian())
        png_set_swap(io->png);            /* only acts on 16 bits */
    (void)png_set_interlace_handling(io->png);
    png_read_update_info(io->png, io->info);

    *depth = png_get_bit_depth(io->png, io->info);
    if ((*depth != 8 && *depth != 16) || (want && *depth != want)
        || png_get_rowbytes(io->png, io->info) != (size_t)*W * nc * (*depth / 8))
        png_error(io->png, "unexpected row size");
    return 1;
}

/* Decode the image into dst */
static int read_pixels(PngIO *io, unsigned char *dst) {
    if (setjmp(io->jmpbuf)) return 0;

    size_t      rowbytes = png_get_rowbytes(io->png, io->info);
    png_uint_32 H = png_get_image_height(io->png, io->info);
    io->rows = (png_bytep *)malloc(H * sizeof(png_bytep));
    if (!io->rows) png_error(io->png, "out of memory");
    for (png_uint_32 y = 0; y < H; y++)
        io->rows[y] = dst + (size_t)y * rowbytes;
    png_read_image(io->png, io->rows);
    return 1;
}

/* Outside the functions that call setjmp: gcc keeps the variables of those
   in memory, which slows the loops. */
static void byte_to_float(PDL_Float *f, const PDL_Byte *b, size_t n) {
    for (size_t i = 0; i < n; i++) f[i] = b[i] * (1.0f / 255.0f);
}
static void ushort_to_float(PDL_Float *f, const PDL_Ushort *b, size_t n) {
    for (size_t i = 0; i < n; i++) f[i] = b[i] * (1.0f / 65535.0f);
}

/* The part of pdl_png_read between opening and closing; *out is set as soon
   as the ndarray exists, and the caller destroys it on error */
static pdl_error read_open(Core *PDL, const char *fn, PngIO *io, int nc, int type, pdl **out) {
    pdl_error   PDL_err = {0, NULL, 0};
    png_uint_32 W = 0, H = 0;
    int         depth = 0;

    if (!read_header(io, nc, type == PDL_B ? 8 : type == PDL_US ? 16 : 0, &W, &H, &depth))
        return PDL->make_error(PDL_EUSERERROR, "%s: libpng error: %s", fn, io->msg);

    PDL_Indx dims[3] = {nc, W, H};
    pdl *p = *out = PDL->pdlnew();
    if (!p) return PDL->make_error(PDL_EUSERERROR, "%s: pdlnew failed", fn);
    p->datatype = type;
    PDL_RETERROR(PDL_err, PDL->setdims(p, dims, 3));
    PDL_RETERROR(PDL_err, PDL->allocdata(p));

    /* byte and ushort are decoded in place; float needs a buffer */
    unsigned char *dst = (unsigned char *)p->data;
    if (type == PDL_F) {
        dst = io->buf = (unsigned char *)malloc((size_t)p->nvals * (depth / 8));
        if (!dst) return PDL->make_error(PDL_EUSERERROR, "%s: out of memory", fn);
    }
    if (!read_pixels(io, dst))
        return PDL->make_error(PDL_EUSERERROR, "%s: libpng error: %s", fn, io->msg);
    if (type == PDL_F) {
        if (depth == 8)
            byte_to_float((PDL_Float *)p->data, (PDL_Byte *)dst, (size_t)p->nvals);
        else
            ushort_to_float((PDL_Float *)p->data, (PDL_Ushort *)dst, (size_t)p->nvals);
    }
    return PDL_err;
}

pdl_error pdl_png_read(Core *PDL, const char *fn, const char *filename, int nc, int type, pdl **out) {
    pdl_error PDL_err = {0, NULL, 0};
    PngIO     io;

    *out = NULL;
    if (type != PDL_F && type != PDL_B && type != PDL_US)
        return PDL->make_error(PDL_EUSERERROR, "%s: type must be float, byte or ushort", fn);
    memset(&io, 0, sizeof io);
    io.fp = fopen(filename, "rb");
    if (!io.fp)
        return PDL->make_error(PDL_EUSERERROR, "%s: cannot open '%s': %s",
                               fn, filename, strerror(errno));

    io.png = png_create_read_struct(PNG_LIBPNG_VER_STRING, &io, png_error_fn, png_warn_fn);
    if (io.png) io.info = png_create_info_struct(io.png);
    if (!io.info)
        PDL_err = PDL->make_error(PDL_EUSERERROR, "%s: cannot set up libpng", fn);
    else
        PDL_err = read_open(PDL, fn, &io, nc, type, out);
    png_destroy_read_struct(&io.png, &io.info, NULL);
    free(io.rows);
    free(io.buf);
    fclose(io.fp);
    if (PDL_err.error && *out) { PDL->destroy(*out); *out = NULL; }
    return PDL_err;
}

/* ------------------------------------------------------------------ */
/* Writing                                                             */
/* ------------------------------------------------------------------ */

/* 0..1 -> 0..255 or 0..65535, clamped, NaN -> 0 */
static void float_to_byte(PDL_Byte *b, const PDL_Float *src, size_t n) {
    for (size_t i = 0; i < n; i++) {
        float v = src[i] * 255.0f + 0.5f;
        v = v > 0.0f   ? v : 0.0f;
        v = v < 255.0f ? v : 255.0f;
        b[i] = (PDL_Byte)v;
    }
}
static void float_to_ushort(PDL_Ushort *b, const PDL_Float *src, size_t n) {
    for (size_t i = 0; i < n; i++) {
        double v = src[i] * 65535.0 + 0.5;    /* float would round 65534.5 up */
        v = v > 0.0     ? v : 0.0;
        v = v < 65535.0 ? v : 65535.0;
        b[i] = (PDL_Ushort)v;
    }
}

typedef struct {
    const unsigned char *data;    /* depth 16: in the order of the machine */
    int                  C, depth;
    png_uint_32          W, H;
} PngImage;

/* Write an image; where to is set by the caller (png_init_io, png_set_write_fn) */
static int write_body(PngIO *io, const PngImage *im, const PngWriteOpt *opt) {
    if (setjmp(io->jmpbuf)) return 0;

    int    drop = im->C == 4 && !opt->alpha;
    size_t rowbytes = (size_t)im->W * im->C * (im->depth / 8);

    png_set_IHDR(io->png, io->info, im->W, im->H, im->depth,
                 im->C == 4 && !drop ? PNG_COLOR_TYPE_RGB_ALPHA : PNG_COLOR_TYPE_RGB,
                 PNG_INTERLACE_NONE,
                 PNG_COMPRESSION_TYPE_DEFAULT, PNG_FILTER_TYPE_DEFAULT);
    png_set_compression_level(io->png, opt->level);
    png_set_filter(io->png, 0, opt->filter);
    png_write_info(io->png, io->info);

    /* transforms: set after png_write_info (filler uses the IHDR color type) */
    if (opt->bgr)
        png_set_bgr(io->png);
    if (drop)
        png_set_filler(io->png, 0, PNG_FILLER_AFTER);
    if (im->depth == 16 && little_endian())
        png_set_swap(io->png);

    /* libpng copies each row before transforming; the input is not modified */
    for (png_uint_32 y = 0; y < im->H; y++)
        png_write_row(io->png, im->data + (size_t)y * rowbytes);
    png_write_end(io->png, NULL);
    return 1;
}

/* Dims and options that both writers check; fn is the name used in messages */
static pdl_error check_image(Core *PDL, const char *fn, pdl *p, const PngWriteOpt *opt) {
    pdl_error PDL_err = {0, NULL, 0};
    /* the dims of a slice are not known until this is called */
    PDL_RETERROR(PDL_err, PDL->make_physdims(p));
    if (p->ndims != 3)
        return PDL->make_error(PDL_EUSERERROR,
            "%s: input must have 3 dims (C, W, H), got %d", fn, (int)p->ndims);
    if (p->dims[1] < 1 || p->dims[2] < 1
        || p->dims[1] > PNG_UINT_31_MAX || p->dims[2] > PNG_UINT_31_MAX)
        return PDL->make_error(PDL_EUSERERROR, "%s: cannot write an image of %ldx%ld",
                               fn, (long)p->dims[1], (long)p->dims[2]);
    if (opt->level < 0 || opt->level > 9)
        return PDL->make_error(PDL_EUSERERROR, "%s: level must be 0..9, got %d", fn, opt->level);
    return PDL_err;
}

/* the names are in @FILTER in PNG.pm, in this order */
int pdl_png_filter(int i) {
    static const int f[] = {PNG_FILTER_NONE, PNG_FILTER_SUB, PNG_FILTER_UP,
                            PNG_FILTER_AVG, PNG_FILTER_PAETH, PNG_ALL_FILTERS};
    return i >= 0 && i < (int)(sizeof f / sizeof f[0]) ? f[i] : PNG_FILTER_NONE;
}

pdl_error pdl_png_write(Core *PDL, pdl *p, const char *filename, int depth, const PngWriteOpt *opt) {
    pdl_error PDL_err = {0, NULL, 0};
    PngIO     io;
    PngImage  im;
    pdl      *q = p;      /* p, or p as float */

    PDL_RETERROR(PDL_err, check_image(PDL, "wpng", p, opt));
    if (p->dims[0] != 3)
        return PDL->make_error(PDL_EUSERERROR,
            "wpng: dim(0) must be 3 (C), got %ld", (long)p->dims[0]);

    int asis = p->datatype == PDL_B || p->datatype == PDL_US;
    if (!asis) {
        q = PDL->get_convertedpdl(p, PDL_F);
        if (!q) return PDL->make_error(PDL_EUSERERROR, "wpng: type conversion failed");
    }
    PDL_err = PDL->make_physical(q);

    memset(&io, 0, sizeof io);
    im.C = 3; im.depth = depth;
    im.W = (png_uint_32)p->dims[1]; im.H = (png_uint_32)p->dims[2];
    im.data = (const unsigned char *)q->data;
    if (!PDL_err.error && !asis) {
        size_t n = (size_t)q->nvals;
        im.data = io.buf = (unsigned char *)malloc(n * (depth / 8));
        if (!io.buf)
            PDL_err = PDL->make_error(PDL_EUSERERROR, "wpng: out of memory");
        else if (depth == 8)
            float_to_byte((PDL_Byte *)io.buf, (PDL_Float *)q->data, n);
        else
            float_to_ushort((PDL_Ushort *)io.buf, (PDL_Float *)q->data, n);
    }
    if (!PDL_err.error) {
        io.fp = fopen(filename, "wb");
        if (!io.fp)
            PDL_err = PDL->make_error(PDL_EUSERERROR, "wpng: cannot open '%s': %s",
                                      filename, strerror(errno));
    }
    if (io.fp) {
        io.png = png_create_write_struct(PNG_LIBPNG_VER_STRING, &io, png_error_fn, png_warn_fn);
        if (io.png) io.info = png_create_info_struct(io.png);
        if (io.info) png_init_io(io.png, io.fp);
        if (!io.info)
            PDL_err = PDL->make_error(PDL_EUSERERROR, "wpng: cannot set up libpng");
        else if (!write_body(&io, &im, opt))
            PDL_err = PDL->make_error(PDL_EUSERERROR, "wpng: libpng error: %s", io.msg);
        png_destroy_write_struct(&io.png, &io.info);
        /* a full disk may show up only when the last buffer is flushed */
        if (fclose(io.fp) != 0 && !PDL_err.error)
            PDL_err = PDL->make_error(PDL_EUSERERROR, "wpng: cannot write '%s': %s",
                                      filename, strerror(errno));
    }
    free(io.buf);
    if (q != p) PDL->destroy(q);
    return PDL_err;
}

/* png_encode: the bytes go to a Perl SV */
static void png_mem_write_fn(png_structp png, png_bytep data, png_size_t len) {
    dTHX;
    sv_catpvn((SV *)png_get_io_ptr(png), (const char *)data, (STRLEN)len);
}

static void png_mem_flush_fn(png_structp png) {
    (void)png;
}

pdl_error pdl_png_encode(Core *PDL, pdl *p, const PngWriteOpt *opt, SV *out) {
    pdl_error PDL_err = {0, NULL, 0};
    PngIO     io;
    PngImage  im;

    PDL_RETERROR(PDL_err, check_image(PDL, "png_encode", p, opt));
    if (p->datatype != PDL_B && p->datatype != PDL_US)
        return PDL->make_error(PDL_EUSERERROR, "png_encode: input must be of type byte or ushort");
    if (p->dims[0] != 3 && p->dims[0] != 4)
        return PDL->make_error(PDL_EUSERERROR,
            "png_encode: dim(0) must be 3 or 4 (C), got %ld", (long)p->dims[0]);
    if (opt->alpha && p->dims[0] != 4)
        return PDL->make_error(PDL_EUSERERROR,
            "png_encode: alpha => 1 needs 4 channels, got %ld", (long)p->dims[0]);

    PDL_RETERROR(PDL_err, PDL->make_physical(p));   /* slices etc. -> contiguous data */
    im.data = (const unsigned char *)p->data;
    im.C = (int)p->dims[0]; im.depth = p->datatype == PDL_US ? 16 : 8;
    im.W = (png_uint_32)p->dims[1]; im.H = (png_uint_32)p->dims[2];

    memset(&io, 0, sizeof io);
    io.png = png_create_write_struct(PNG_LIBPNG_VER_STRING, &io, png_error_fn, png_warn_fn);
    if (io.png) io.info = png_create_info_struct(io.png);
    if (io.info) png_set_write_fn(io.png, out, png_mem_write_fn, png_mem_flush_fn);
    if (!io.info)
        PDL_err = PDL->make_error(PDL_EUSERERROR, "png_encode: cannot set up libpng");
    else if (!write_body(&io, &im, opt))
        PDL_err = PDL->make_error(PDL_EUSERERROR, "png_encode: libpng error: %s", io.msg);
    png_destroy_write_struct(&io.png, &io.info);
    return PDL_err;
}
