/* avf_writer.h - plain C interface to the AVFoundation movie writer (avf_writer.m) */
#ifndef PDL_AVF_WRITER_H
#define PDL_AVF_WRITER_H
#include <stddef.h>
#include <stdint.h>

/* All functions report failure through err (always NUL-terminated).
 * num/den is the frame rate as a fraction (30000/1001 for 29.97 fps).
 * quality: 0..1, or negative to use bitrate (bits per second) instead. */
void *avf_open(const char *path, int width, int height, int32_t num, int32_t den,
               double quality, int64_t bitrate, char *err, size_t errlen);

/* Wait until the encoder wants a frame, and lock an empty NV12 pixel buffer. Fills the
 * address and the length of a row in bytes of its two planes, Y and CbCr. 0 on success. */
int avf_frame_begin(void *handle, void *addr[2], size_t stride[2], char *err, size_t errlen);

/* Unlock the buffer filled after avf_frame_begin and append it. 0 on success. */
int avf_frame_end(void *handle, char *err, size_t errlen);

/* Finish the file and wait for it. 0 on success. The handle stays valid. */
int avf_finish(void *handle, char *err, size_t errlen);

/* Release the handle. A file that was not finished is cancelled. */
void avf_free(void *handle);
#endif
