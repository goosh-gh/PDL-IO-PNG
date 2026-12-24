/* pdl_png.h - functions of pdl_png.c, called from PNG.xs */
#ifndef PDL_PNG_H
#define PDL_PNG_H

/* PNG file -> new float ndarray [nc, W, H]; fn is the name used in messages */
pdl_error pdl_png_read(Core *PDL, const char *fn, const char *filename, int nc, pdl **out);

/* [3, W, H] of any type, values 0..1 -> 8-bit RGB PNG file */
pdl_error pdl_png_write(Core *PDL, pdl *p, const char *filename);

/* byte [3 or 4, W, H] -> PNG bytes appended to out */
pdl_error pdl_png_encode(Core *PDL, pdl *p, int bgr, int alpha, int level, SV *out);

#endif
