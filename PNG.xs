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
rpng(filename)
    char *filename
  CODE:
    PDL->barf_if_error(pdl_png_read(PDL, "rpng", filename, 3, &RETVAL));
  OUTPUT:
    RETVAL

pdl *
rpnga(filename)
    char *filename
  CODE:
    PDL->barf_if_error(pdl_png_read(PDL, "rpnga", filename, 4, &RETVAL));
  OUTPUT:
    RETVAL

void
wpng(img, filename)
    pdl  *img
    char *filename
  CODE:
    PDL->barf_if_error(pdl_png_write(PDL, img, filename));

SV *
_png_encode(img, bgr, alpha, level)
    pdl *img
    int  bgr
    int  alpha
    int  level
  CODE:
    /* mortal until it is returned, so that barf does not leak it */
    RETVAL = sv_2mortal(newSVpvn("", 0));
    if (img->nvals > 0) SvGROW(RETVAL, (STRLEN)img->nvals / 4 + 4096);
    PDL->barf_if_error(pdl_png_encode(PDL, img, bgr, alpha, level, RETVAL));
    SvREFCNT_inc_simple_void(RETVAL);
  OUTPUT:
    RETVAL
