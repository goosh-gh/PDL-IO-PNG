/* PNG.xs - XS glue for PDL::IO::PNG */

#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "pdl.h"
#include "pdlcore.h"
#include "pdl_png.h"

static Core *PDL = NULL;

MODULE = PDL::IO::PNG   PACKAGE = PDL::IO::PNG

PROTOTYPES: DISABLE

BOOT:
   perl_require_pv("PDL/Core.pm");
   if (SvTRUE(ERRSV)) Perl_croak(aTHX_ "%s", SvPV_nolen(ERRSV));
   {
     SV *CoreSV = perl_get_sv("PDL::SHARE", FALSE);
     if (!CoreSV)
       Perl_croak(aTHX_ "We require the PDL::Core module, which was not found");
     PDL = INT2PTR(Core*, SvIV(CoreSV));
     if (!PDL)
       Perl_croak(aTHX_ "Got NULL pointer for PDL");
     if (PDL->Version != PDL_CORE_VERSION)
       Perl_croak(aTHX_ "PDL::IO::PNG needs to be recompiled against the newly installed PDL");
   }

pdl *
_read(name, filename, nc, type)
    char *name
    char *filename
    int   nc
    int   type
  CODE:
    PDL->barf_if_error(pdl_png_read(PDL, name, filename, nc, type, &RETVAL));
  OUTPUT:
    RETVAL

void
_write(img, filename, depth, level, filter)
    pdl  *img
    char *filename
    int   depth
    int   level
    int   filter
  PREINIT:
    PngWriteOpt opt;
  CODE:
    opt.bgr = 0; opt.alpha = 0; opt.level = level; opt.filter = pdl_png_filter(filter);
    PDL->barf_if_error(pdl_png_write(PDL, img, filename, depth, &opt));

SV *
_encode(img, bgr, alpha, level, filter)
    pdl *img
    int  bgr
    int  alpha
    int  level
    int  filter
  PREINIT:
    PngWriteOpt opt;
  CODE:
    opt.bgr = bgr; opt.alpha = alpha; opt.level = level; opt.filter = pdl_png_filter(filter);
    /* mortal until it is returned, so that barf does not leak it */
    RETVAL = sv_2mortal(newSVpvn("", 0));
    if (img->nvals > 0) SvGROW(RETVAL, (STRLEN)img->nvals / 4 + 4096);
    PDL->barf_if_error(pdl_png_encode(PDL, img, &opt, RETVAL));
    SvREFCNT_inc_simple_void(RETVAL);
  OUTPUT:
    RETVAL
