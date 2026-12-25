#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "avf_writer.h"

MODULE = PDL::IO::Movie::AVFoundation  PACKAGE = PDL::IO::Movie::AVFoundation

PROTOTYPES: DISABLE

IV
_open(path, w, h, num, den, quality, bitrate)
    const char *path
    int w
    int h
    int num
    int den
    double quality
    double bitrate
  PREINIT:
    char err[2048] = "";
  CODE:
    RETVAL = PTR2IV(avf_open(path, w, h, num, den, quality, (int64_t)bitrate, err, sizeof err));
    if (!RETVAL) croak("PDL::IO::Movie: %s: %s\n", path, err);
  OUTPUT:
    RETVAL

void
_frame_begin(handle)
    IV handle
  PREINIT:
    char err[2048] = "";
    size_t stride[2] = { 0, 0 };
    void *addr[2] = { NULL, NULL };
    int i;
  PPCODE:
    if (avf_frame_begin(INT2PTR(void *, handle), addr, stride, err, sizeof err)) croak("PDL::IO::Movie: %s\n", err);
    EXTEND(SP, 4);
    for (i = 0; i < 2; i++) {
      mPUSHi(PTR2IV(addr[i]));
      mPUSHi((IV)stride[i]);
    }

void
_frame_end(handle)
    IV handle
  PREINIT:
    char err[2048] = "";
  CODE:
    if (avf_frame_end(INT2PTR(void *, handle), err, sizeof err)) croak("PDL::IO::Movie: %s\n", err);

void
_finish(handle)
    IV handle
  PREINIT:
    char err[2048] = "";
  CODE:
    if (avf_finish(INT2PTR(void *, handle), err, sizeof err)) croak("PDL::IO::Movie: %s\n", err);

void
_free(handle)
    IV handle
  CODE:
    avf_free(INT2PTR(void *, handle));
