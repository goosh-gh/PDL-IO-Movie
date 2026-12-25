/* avf_writer.m - write H.264 mp4 files with AVFoundation. Compile with -fobjc-arc. */
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include "avf_writer.h"

/* give up when the encoder accepts no frame for this long */
#define AVF_TIMEOUT_S 60.0

@interface PDLAVFWriter : NSObject {
@public
    AVAssetWriter *writer;
    AVAssetWriterInput *input;
    AVAssetWriterInputPixelBufferAdaptor *adaptor;
    CVPixelBufferRef frame;      /* locked between frame_begin and frame_end */
    int64_t count;
    int32_t num, den;
    BOOL finished;
    BOOL smpte_c;                /* which primaries the file is tagged with */
}
@end
@implementation PDLAVFWriter
@end

static void set_err(char *err, size_t n, NSString *what, NSError *e) {
    NSString *s = e ? [NSString stringWithFormat:@"%@: %@ (%@ %ld%@)", what, e.localizedDescription,
                       e.domain, (long)e.code,
                       e.userInfo[NSUnderlyingErrorKey]
                         ? [NSString stringWithFormat:@"; %@", e.userInfo[NSUnderlyingErrorKey]] : @""]
                    : what;
    snprintf(err, n, "%s", s.UTF8String);
}

static double now_s(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + 1e-9 * t.tv_nsec;
}

void *avf_open(const char *path, int width, int height, int32_t num, int32_t den,
               double quality, int64_t bitrate, char *err, size_t errlen) {
    @autoreleasepool {
        @try {
            NSString *p = [NSFileManager.defaultManager stringWithFileSystemRepresentation:path
                                                                                    length:strlen(path)];
            NSMutableDictionary *comp = [NSMutableDictionary dictionary];
            if (quality >= 0) comp[AVVideoQualityKey] = @(quality);
            else              comp[AVVideoAverageBitRateKey] = @(bitrate);
            comp[AVVideoExpectedSourceFrameRateKey] = @(MAX(1, (int)((double)num / den + 0.5)));
            AVAssetWriterInput *in = nil;
            BOOL smpte_c = NO;
            /* The matrix is BT.601, as readers assume that ignore the tag. The primaries of
             * BT.709 are those of sRGB; if they are refused with this matrix, use SMPTE C. */
            for (;;) {
              @try {
                NSDictionary *settings = @{
                    AVVideoCodecKey  : AVVideoCodecTypeH264,
                    AVVideoWidthKey  : @(width),
                    AVVideoHeightKey : @(height),
                    AVVideoColorPropertiesKey : @{
                        AVVideoColorPrimariesKey   : smpte_c ? AVVideoColorPrimaries_SMPTE_C
                                                             : AVVideoColorPrimaries_ITU_R_709_2,
                        AVVideoTransferFunctionKey : AVVideoTransferFunction_ITU_R_709_2,
                        AVVideoYCbCrMatrixKey      : AVVideoYCbCrMatrix_ITU_R_601_4 },
                    AVVideoCompressionPropertiesKey : comp };

                /* throws NSInvalidArgumentException when the encoder does not know a property */
                in = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:settings];
                break;
              } @catch (NSException *x) {
                if (smpte_c || [x.reason rangeOfString:@"color" options:NSCaseInsensitiveSearch].location == NSNotFound)
                    @throw;
                smpte_c = YES;
              }
            }
            in.expectsMediaDataInRealTime = NO;
            in.mediaTimeScale = num;     /* frame times are exact multiples of den/num */

            NSDictionary *attr = @{
                (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey :
                    @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
                (__bridge NSString *)kCVPixelBufferWidthKey  : @(width),
                (__bridge NSString *)kCVPixelBufferHeightKey : @(height) };

            NSError *e = nil;
            /* AVAssetWriter does not overwrite; unlink leaves directories alone */
            unlink(path);
            AVAssetWriter *wr = [AVAssetWriter assetWriterWithURL:[NSURL fileURLWithPath:p]
                                                         fileType:AVFileTypeMPEG4 error:&e];
            if (!wr) { set_err(err, errlen, @"cannot create the writer", e); return NULL; }
            if (![wr canAddInput:in]) {
                set_err(err, errlen, @"these video settings are not accepted", wr.error); return NULL;
            }
            AVAssetWriterInputPixelBufferAdaptor *ad = [AVAssetWriterInputPixelBufferAdaptor
                assetWriterInputPixelBufferAdaptorWithAssetWriterInput:in sourcePixelBufferAttributes:attr];
            [wr addInput:in];
            if (![wr startWriting]) { set_err(err, errlen, @"cannot start writing", wr.error); return NULL; }
            [wr startSessionAtSourceTime:kCMTimeZero];

            PDLAVFWriter *h = [PDLAVFWriter new];
            h->writer = wr; h->input = in; h->adaptor = ad;
            h->num = num; h->den = den; h->smpte_c = smpte_c;
            return (void *)CFBridgingRetain(h);
        } @catch (NSException *x) {
            set_err(err, errlen, [NSString stringWithFormat:@"%@: %@", x.name, x.reason], nil);
            return NULL;
        }
    }
}

int avf_frame_begin(void *handle, void *addr[2], size_t stride[2], char *err, size_t errlen) {
    PDLAVFWriter *h = (__bridge PDLAVFWriter *)handle;
    @autoreleasepool {
        @try {
            if (h->finished || h->frame) { set_err(err, errlen, @"called out of order", nil); return -1; }
            double t0 = now_s();
            while (!h->input.readyForMoreMediaData) {
                if (h->writer.status != AVAssetWriterStatusWriting) {
                    set_err(err, errlen, @"writing stopped", h->writer.error); return -1;
                }
                if (now_s() - t0 > AVF_TIMEOUT_S) {
                    set_err(err, errlen, @"the encoder accepts no more frames (timeout)", nil); return -1;
                }
                usleep(200);
            }
            CVPixelBufferPoolRef pool = h->adaptor.pixelBufferPool;
            if (!pool) { set_err(err, errlen, @"no pixel buffer pool", h->writer.error); return -1; }
            CVPixelBufferRef b = NULL;
            CVReturn r = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &b);
            if (r != kCVReturnSuccess || !b) {
                set_err(err, errlen, [NSString stringWithFormat:@"no pixel buffer (CVReturn %d)", (int)r], nil);
                return -1;
            }
            /* the same tags as the output, so that the values are not converted */
            CVBufferSetAttachment(b, kCVImageBufferColorPrimariesKey,
                                  h->smpte_c ? kCVImageBufferColorPrimaries_SMPTE_C
                                             : kCVImageBufferColorPrimaries_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);
            CVBufferSetAttachment(b, kCVImageBufferTransferFunctionKey,
                                  kCVImageBufferTransferFunction_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);
            CVBufferSetAttachment(b, kCVImageBufferYCbCrMatrixKey,
                                  kCVImageBufferYCbCrMatrix_ITU_R_601_4, kCVAttachmentMode_ShouldPropagate);
            r = CVPixelBufferLockBaseAddress(b, 0);
            if (r != kCVReturnSuccess) {
                CVPixelBufferRelease(b);
                set_err(err, errlen, [NSString stringWithFormat:@"cannot lock the pixel buffer (CVReturn %d)", (int)r], nil);
                return -1;
            }
            h->frame = b;
            for (int i = 0; i < 2; i++) {
                addr[i]   = CVPixelBufferGetBaseAddressOfPlane(b, i);
                stride[i] = CVPixelBufferGetBytesPerRowOfPlane(b, i);
            }
            return 0;
        } @catch (NSException *x) {
            set_err(err, errlen, [NSString stringWithFormat:@"%@: %@", x.name, x.reason], nil);
            return -1;
        }
    }
}

static void drop_frame(PDLAVFWriter *h) {
    if (!h->frame) return;
    CVPixelBufferUnlockBaseAddress(h->frame, 0);
    CVPixelBufferRelease(h->frame);
    h->frame = NULL;
}

int avf_frame_end(void *handle, char *err, size_t errlen) {
    PDLAVFWriter *h = (__bridge PDLAVFWriter *)handle;
    @autoreleasepool {
        if (!h->frame) { set_err(err, errlen, @"called out of order", nil); return -1; }
        CVPixelBufferRef b = h->frame;
        CVPixelBufferUnlockBaseAddress(b, 0);
        h->frame = NULL;
        int ok = 0;
        @try {
            ok = [h->adaptor appendPixelBuffer:b
                          withPresentationTime:CMTimeMake(h->count * h->den, h->num)];
            if (ok) h->count++;
            else set_err(err, errlen, @"cannot append the frame", h->writer.error);
        } @catch (NSException *x) {
            ok = 0;
            set_err(err, errlen, [NSString stringWithFormat:@"%@: %@", x.name, x.reason], nil);
        }
        CVPixelBufferRelease(b);
        return ok ? 0 : -1;
    }
}

int avf_finish(void *handle, char *err, size_t errlen) {
    PDLAVFWriter *h = (__bridge PDLAVFWriter *)handle;
    @autoreleasepool {
        @try {
            drop_frame(h);
            if (h->finished) return 0;
            h->finished = YES;
            if (h->writer.status != AVAssetWriterStatusWriting) {
                set_err(err, errlen, @"writing stopped", h->writer.error); return -1;
            }
            [h->input markAsFinished];
            /* without this the last frame has no duration of its own */
            [h->writer endSessionAtSourceTime:CMTimeMake(h->count * h->den, h->num)];
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            [h->writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
            dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
            if (h->writer.status != AVAssetWriterStatusCompleted) {
                set_err(err, errlen, @"cannot finish the file", h->writer.error); return -1;
            }
            return 0;
        } @catch (NSException *x) {
            set_err(err, errlen, [NSString stringWithFormat:@"%@: %@", x.name, x.reason], nil);
            return -1;
        }
    }
}

void avf_free(void *handle) {
    if (!handle) return;
    @autoreleasepool {
        PDLAVFWriter *h = CFBridgingRelease(handle);
        @try {
            drop_frame(h);
            if (!h->finished && h->writer.status == AVAssetWriterStatusWriting) [h->writer cancelWriting];
        } @catch (NSException *x) { }
    }
}
