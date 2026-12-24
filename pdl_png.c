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

/* Decode into io->buf, nc (3 or 4) channels of *depth (8 or 16) bits */
static int read_body(PngIO *io, int nc, png_uint_32 *W, png_uint_32 *H, int *depth) {
    if (setjmp(io->jmpbuf)) return 0;

    png_init_io(io->png, io->fp);
    png_read_info(io->png, io->info);
    *W = png_get_image_width(io->png, io->info);
    *H = png_get_image_height(io->png, io->info);

    /* palette -> RGB, grey of 1/2/4 bits -> 8 bits, tRNS -> alpha */
    png_set_expand(io->png);
    png_set_gray_to_rgb(io->png);
    if (nc == 3)
        png_set_strip_alpha(io->png);     /* also drops the alpha made from tRNS */
    else
        png_set_add_alpha(io->png, 0xffff, PNG_FILLER_AFTER);  /* only if there is none */
    (void)png_set_interlace_handling(io->png);
    png_read_update_info(io->png, io->info);

    *depth = png_get_bit_depth(io->png, io->info);
    size_t rowbytes = png_get_rowbytes(io->png, io->info);
    if ((*depth != 8 && *depth != 16)
        || rowbytes != (size_t)*W * nc * (*depth / 8))
        png_error(io->png, "unexpected row size");
    if (rowbytes > (size_t)-1 / *H)
        png_error(io->png, "image too large");

    io->buf  = (unsigned char *)malloc(rowbytes * *H);
    io->rows = (png_bytep *)malloc(*H * sizeof(png_bytep));
    if (!io->buf || !io->rows)
        png_error(io->png, "out of memory");
    for (png_uint_32 y = 0; y < *H; y++)
        io->rows[y] = io->buf + (size_t)y * rowbytes;
    png_read_image(io->png, io->rows);
    return 1;
}

pdl_error pdl_png_read(Core *PDL, const char *fn, const char *filename, int nc, pdl **out) {
    pdl_error   PDL_err = {0, NULL, 0};
    PngIO       io;
    png_uint_32 W = 0, H = 0;
    int         depth = 0;
    pdl        *p;

    *out = NULL;
    memset(&io, 0, sizeof io);
    io.fp = fopen(filename, "rb");
    if (!io.fp)
        return PDL->make_error(PDL_EUSERERROR, "%s: cannot open '%s': %s",
                               fn, filename, strerror(errno));

    io.png = png_create_read_struct(PNG_LIBPNG_VER_STRING, &io, png_error_fn, png_warn_fn);
    if (io.png) io.info = png_create_info_struct(io.png);
    if (!io.info)
        PDL_err = PDL->make_error(PDL_EUSERERROR, "%s: cannot set up libpng", fn);
    else if (!read_body(&io, nc, &W, &H, &depth))
        PDL_err = PDL->make_error(PDL_EUSERERROR, "%s: libpng error: %s", fn, io.msg);
    png_destroy_read_struct(&io.png, &io.info, NULL);
    free(io.rows);
    fclose(io.fp);
    if (PDL_err.error) { free(io.buf); return PDL_err; }

    p = PDL->pdlnew();
    if (!p) {
        free(io.buf);
        return PDL->make_error(PDL_EUSERERROR, "%s: pdlnew failed", fn);
    }
    PDL_Indx dims[3] = {nc, W, H};
    p->datatype = PDL_F;
    PDL_err = PDL->setdims(p, dims, 3);
    if (!PDL_err.error) PDL_err = PDL->allocdata(p);
    if (PDL_err.error) {
        free(io.buf);
        PDL->destroy(p);
        return PDL_err;
    }

    PDL_Float *f = (PDL_Float *)p->data;
    PDL_Indx   n = p->nvals;
    const unsigned char *b = io.buf;
    if (depth == 8)
        for (PDL_Indx i = 0; i < n; i++)
            f[i] = b[i] * (1.0f / 255.0f);
    else                                  /* 16 bits, high byte first */
        for (PDL_Indx i = 0; i < n; i++)
            f[i] = (float)(b[2 * i] << 8 | b[2 * i + 1]) * (1.0f / 65535.0f);
    free(io.buf);
    *out = p;
    return PDL_err;
}

/* ------------------------------------------------------------------ */
/* Writing                                                             */
/* ------------------------------------------------------------------ */

/* 0..1 -> 0..255, clamped, NaN -> 0. Not inside write_body: gcc keeps the
   variables of a function that calls setjmp in memory, which slows the loop. */
static void float_to_byte(unsigned char *b, const PDL_Float *src, size_t n) {
    for (size_t i = 0; i < n; i++) {
        float v = src[i] * 255.0f + 0.5f;
        v = v > 0.0f   ? v : 0.0f;
        v = v < 255.0f ? v : 255.0f;
        b[i] = (unsigned char)v;
    }
}

/* io->buf holds 8-bit RGB */
static int write_body(PngIO *io, png_uint_32 W, png_uint_32 H) {
    if (setjmp(io->jmpbuf)) return 0;

    png_init_io(io->png, io->fp);
    png_set_IHDR(io->png, io->info, W, H, 8, PNG_COLOR_TYPE_RGB, PNG_INTERLACE_NONE,
                 PNG_COMPRESSION_TYPE_DEFAULT, PNG_FILTER_TYPE_DEFAULT);
    png_set_compression_level(io->png, 1);
    png_set_filter(io->png, 0, PNG_FILTER_NONE);
    png_write_info(io->png, io->info);
    for (png_uint_32 y = 0; y < H; y++)
        png_write_row(io->png, io->buf + (size_t)y * W * 3);
    png_write_end(io->png, NULL);
    return 1;
}

pdl_error pdl_png_write(Core *PDL, pdl *p, const char *filename) {
    pdl_error PDL_err = {0, NULL, 0};
    PngIO     io;
    pdl      *pf;

    /* the dims of a slice are not known until this is called */
    PDL_RETERROR(PDL_err, PDL->make_physdims(p));
    if (p->ndims != 3)
        return PDL->make_error(PDL_EUSERERROR,
            "wpng: input must have 3 dims (3, W, H), got %d", (int)p->ndims);
    if (p->dims[0] != 3)
        return PDL->make_error(PDL_EUSERERROR,
            "wpng: dim(0) must be 3 (C), got %ld", (long)p->dims[0]);
    if (p->dims[1] < 1 || p->dims[2] < 1
        || p->dims[1] > PNG_UINT_31_MAX || p->dims[2] > PNG_UINT_31_MAX)
        return PDL->make_error(PDL_EUSERERROR,
            "wpng: cannot write an image of %ldx%ld", (long)p->dims[1], (long)p->dims[2]);

    pf = PDL->get_convertedpdl(p, PDL_F);
    if (!pf) return PDL->make_error(PDL_EUSERERROR, "wpng: type conversion failed");
    PDL_err = PDL->make_physical(pf);

    memset(&io, 0, sizeof io);
    if (!PDL_err.error) {
        io.buf = (unsigned char *)malloc((size_t)pf->nvals);
        if (!io.buf)
            PDL_err = PDL->make_error(PDL_EUSERERROR, "wpng: out of memory");
    }
    if (!PDL_err.error) {
        float_to_byte(io.buf, (PDL_Float *)pf->data, (size_t)pf->nvals);
        io.fp = fopen(filename, "wb");
        if (!io.fp)
            PDL_err = PDL->make_error(PDL_EUSERERROR, "wpng: cannot open '%s': %s",
                                      filename, strerror(errno));
    }
    if (io.fp) {
        io.png = png_create_write_struct(PNG_LIBPNG_VER_STRING, &io, png_error_fn, png_warn_fn);
        if (io.png) io.info = png_create_info_struct(io.png);
        if (!io.info)
            PDL_err = PDL->make_error(PDL_EUSERERROR, "wpng: cannot set up libpng");
        else if (!write_body(&io, (png_uint_32)pf->dims[1], (png_uint_32)pf->dims[2]))
            PDL_err = PDL->make_error(PDL_EUSERERROR, "wpng: libpng error: %s", io.msg);
        png_destroy_write_struct(&io.png, &io.info);
        /* a full disk may show up only when the last buffer is flushed */
        if (fclose(io.fp) != 0 && !PDL_err.error)
            PDL_err = PDL->make_error(PDL_EUSERERROR, "wpng: cannot write '%s': %s",
                                      filename, strerror(errno));
    }
    free(io.buf);
    if (pf != p) PDL->destroy(pf);
    return PDL_err;
}

/* ------------------------------------------------------------------ */
/* png_encode - byte [C, W, H] (C = 3 or 4) -> PNG bytes in a Perl SV */
/*   bgr   : input order is B,G,R(,A)  (png_set_bgr)                  */
/*   alpha : for C=4, 1 = write RGBA, 0 = drop 4th byte, write RGB    */
/*   level : zlib compression level 0..9                              */
/* ------------------------------------------------------------------ */
static void png_mem_write_fn(png_structp png, png_bytep data, png_size_t len) {
    dTHX;
    sv_catpvn((SV *)png_get_io_ptr(png), (const char *)data, (STRLEN)len);
}

static void png_mem_flush_fn(png_structp png) {
    (void)png;
}

static int encode_body(PngIO *io, SV *out, const pdl *p, int bgr, int alpha, int level) {
    if (setjmp(io->jmpbuf)) return 0;

    int         C = (int)p->dims[0];
    png_uint_32 W = (png_uint_32)p->dims[1], H = (png_uint_32)p->dims[2];
    const unsigned char *src = (const unsigned char *)p->data;

    png_set_write_fn(io->png, out, png_mem_write_fn, png_mem_flush_fn);
    png_set_IHDR(io->png, io->info, W, H, 8,
                 (C == 4 && alpha) ? PNG_COLOR_TYPE_RGB_ALPHA : PNG_COLOR_TYPE_RGB,
                 PNG_INTERLACE_NONE,
                 PNG_COMPRESSION_TYPE_DEFAULT, PNG_FILTER_TYPE_DEFAULT);
    png_set_compression_level(io->png, level);
    png_set_filter(io->png, 0, PNG_FILTER_NONE);
    png_write_info(io->png, io->info);

    /* transforms: set after png_write_info (filler uses the IHDR color type) */
    if (bgr)
        png_set_bgr(io->png);
    if (C == 4 && !alpha)
        png_set_filler(io->png, 0, PNG_FILLER_AFTER);

    /* libpng copies each row before transforming; the input is not modified */
    for (png_uint_32 y = 0; y < H; y++)
        png_write_row(io->png, src + (size_t)y * W * C);
    png_write_end(io->png, NULL);
    return 1;
}

pdl_error pdl_png_encode(Core *PDL, pdl *p, int bgr, int alpha, int level, SV *out) {
    pdl_error PDL_err = {0, NULL, 0};
    PngIO     io;

    PDL_RETERROR(PDL_err, PDL->make_physdims(p));
    if (p->datatype != PDL_B)
        return PDL->make_error(PDL_EUSERERROR, "png_encode: input must be of type byte");
    if (p->ndims != 3)
        return PDL->make_error(PDL_EUSERERROR,
            "png_encode: input must have 3 dims (C, W, H), got %d", (int)p->ndims);
    if (p->dims[0] != 3 && p->dims[0] != 4)
        return PDL->make_error(PDL_EUSERERROR,
            "png_encode: dim(0) must be 3 or 4 (C), got %ld", (long)p->dims[0]);
    if (p->dims[1] < 1 || p->dims[2] < 1
        || p->dims[1] > PNG_UINT_31_MAX || p->dims[2] > PNG_UINT_31_MAX)
        return PDL->make_error(PDL_EUSERERROR,
            "png_encode: cannot write an image of %ldx%ld", (long)p->dims[1], (long)p->dims[2]);
    if (level < 0 || level > 9)
        return PDL->make_error(PDL_EUSERERROR, "png_encode: level must be 0..9, got %d", level);
    if (alpha && p->dims[0] != 4)
        return PDL->make_error(PDL_EUSERERROR,
            "png_encode: alpha => 1 needs 4 channels, got %ld", (long)p->dims[0]);

    PDL_RETERROR(PDL_err, PDL->make_physical(p));   /* slices etc. -> contiguous data */

    memset(&io, 0, sizeof io);
    io.png = png_create_write_struct(PNG_LIBPNG_VER_STRING, &io, png_error_fn, png_warn_fn);
    if (io.png) io.info = png_create_info_struct(io.png);
    if (!io.info)
        PDL_err = PDL->make_error(PDL_EUSERERROR, "png_encode: cannot set up libpng");
    else if (!encode_body(&io, out, p, bgr, alpha, level))
        PDL_err = PDL->make_error(PDL_EUSERERROR, "png_encode: libpng error: %s", io.msg);
    png_destroy_write_struct(&io.png, &io.info);
    return PDL_err;
}
