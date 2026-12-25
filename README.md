# PDL-IO-Movie

Write mp4 (H.264) movies from [PDL](https://pdl.perl.org/), one frame at a time.

```perl
use PDL;
use PDL::IO::Movie;

my $mov = PDL::IO::Movie->new('walk.mp4', fps => 30);
$mov->add($frame);      # byte (3, width, height), RGB, row 0 at the top; also (3, width, height, n)
$mov->close;
```

The first frame sets the size of the movie. Width and height must be even. See
`perldoc PDL::IO::Movie` for the options `quality`, `bitrate` and `driver`.

## Drivers

The first available one is used.

| Driver | Where | Needs |
|---|---|---|
| `ffmpeg` | any system with the `ffmpeg` command in `PATH` | `ffmpeg` with libx264, looked up at run time |
| `avfoundation` | macOS | nothing beyond macOS |

`driver => 'avfoundation'` or `driver => 'ffmpeg'` selects one.

## Why it works this way

**Frames are added one at a time.** `wmpeg` in PDL::IO::Pic takes the whole movie as one
ndarray, and its frame rate is fixed at 25. Here only the current frame is needed: the memory
of the process stayed the same over 6000 frames of 1280x720 with AVFoundation, and over
3000 frames of 640x360 with ffmpeg.

**PDL converts the colours, not the encoder.** H.264 stores YCbCr 4:2:0, not RGB. A PDL::PP
function converts each frame, and ffmpeg gets half the bytes and no conversion to do. That
halved the time of the same ffmpeg command fed with RGB. For AVFoundation the function
writes straight into the encoder's own buffer.

**ffmpeg first, AVFoundation second.** They are about equally fast, and at the same file
size libx264 gives the better picture. AVFoundation is there so that a Mac without ffmpeg
can write movies too.

**ffmpeg is run as a command.** Nothing is linked against its libraries, so it can be
installed or updated without building this module again.

**OpenCV is not a driver.** Its VideoWriter used FFmpeg on both macOS and Linux, and was
slower than the pipe for H.264. An OpenCV built without FFmpeg could not open an mp4 file
for writing.

**The YCbCr matrix is BT.601, and the file says so.** OpenCV up to 4.12 ignores the tag
and always reads as BT.601. A movie written as BT.709 changes its colours there: red
(200, 40, 40) was read as (186, 24, 42) by OpenCV 4.9. Written as BT.601 it was read as
(199, 39, 39), and readers that follow the tag get the right colours as well. A player that
ignores the tag and assumes BT.709 shows shifted colours.

### Measurements

1280x720, 130 frames of a computer-generated walk, Apple M5 Pro, macOS 26.7, including the
time to finish the file. PSNR is against the original frames.

| Method | ms/frame | KB | PSNR dB |
|---|---|---|---|
| this module, `ffmpeg` | 1.6 | 182 | 49.9 |
| this module, `avfoundation` | 1.9 | 174 | 45.9 |
| ffmpeg command fed with RGB, libx264 | 3.6 | 181 | 49.9 |
| PDL::OpenCV VideoWriter, H.264 | 4.5 | 111 | 44.3 |
| `wmpeg` | 11.0 | 118 | 48.9 |

The first three rows were measured with the BT.709 matrix. On Linux (2 cores, a test
pattern) feeding ffmpeg with YCbCr took 7 to 8 ms/frame, with RGB 15 to 16.
`tools/movie_writer_compare.pl` makes this comparison for any movie, and
`tools/movie_rewrite_generations.pl` shows what repeated reading and writing does to the
pixels. Both also use PDL::OpenCV.

## Installation

```sh
perl Makefile.PL
make
make test
make install
```

PDL 2.096 or later is required. On macOS the Xcode command line tools compile the
AVFoundation driver.

## License

Same terms as Perl itself. See [LICENSE](LICENSE).
