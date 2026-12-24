/* pdl_png.h - functions of pdl_png.c, called from PNG.xs */
#ifndef PDL_PNG_H
#define PDL_PNG_H

typedef struct {
    int bgr;      /* the input is B, G, R(, A) */
    int alpha;    /* 4 channels: write the 4th (1) or drop it (0) */
    int level;    /* zlib, 0..9 */
    int filter;   /* from pdl_png_filter */
} PngWriteOpt;

/* PNG file -> new ndarray [nc, W, H] of type PDL_F (0..1), PDL_B or PDL_US;
   fn is the name used in messages */
pdl_error pdl_png_read(Core *PDL, const char *fn, const char *filename, int nc, int type, pdl **out);

/* [3, W, H] -> RGB PNG file. Byte and ushort are written as they are (depth
   must be 8 or 16 to match), other types are taken as 0..1 */
pdl_error pdl_png_write(Core *PDL, pdl *p, const char *filename, int depth, const PngWriteOpt *opt);

/* byte or ushort [3 or 4, W, H] -> PNG bytes appended to out */
pdl_error pdl_png_encode(Core *PDL, pdl *p, const PngWriteOpt *opt, SV *out);

/* number of a filter name in PNG.pm -> libpng filter flags */
int pdl_png_filter(int i);

#endif
