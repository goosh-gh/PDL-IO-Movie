#!/usr/bin/env perl
# movie_writer_compare.pl
#
# ndarray (3, 幅, 高さ, コマ) の RGB byte を mp4 に書く方法を、同じコマで比べる。
#   wmpeg        PDL 本体の PDL::IO::Pic::wmpeg(中で ffmpeg を呼ぶ)。行 0 が一番下の約束なので、上下を逆にして渡す
#   ffmpeg-x264  生の画素を ffmpeg にパイプで渡す(libx264、crf 18)
#   ffmpeg-vt    同じ渡し方で、Mac のハードウェア符号化(h264_videotoolbox)
#   cv-avc1      PDL::OpenCV の VideoWriter、H.264(avc1)
#   cv-mp4v      PDL::OpenCV の VideoWriter、MPEG-4 Part 2(mp4v)
#   *-709        ffmpeg の行を、BT.709 に変換して規格も書く形にしたもの
#   avf-0.65 など PDL::IO::Movie の AVFoundation ドライバ(数字は quality。ffmpeg-vt の -q:v 65 が 0.65 に当たる)。
#   pipe-nv12    PDL::IO::Movie の ffmpeg ドライバ(PP で YCbCr にしてから libx264 crf 18 へ。ffmpeg-x264 と同じ条件。BT.601 と明記)
# 入力の mp4 が BT.601(規格の指定なしを含む)なら、BT.601 で書き戻す行は変換の丸めがほぼ元に戻り、PSNR が高く出る。
# 709 の行とは分けて比べる(pipe-nv12 と avf は BT.601)。「偏り」は R G B の差の平均で、0 から離れていれば色の変換がずれている。
# 出すもの: 1 コマの時間(書き終わりまで含む)、ファイルの大きさ、読み戻したコマ数・大きさ・fps、画質(PSNR、高いほど元に近い)
# 使えない方法は、その理由を出して飛ばす。読み戻しと入力には ffmpeg / ffprobe を使う。
#
# 使い方: perl movie_writer_compare.pl input.mp4 [--fps 30] [--out DIR]
#   PDL::IO::Movie をインストールせずに測るとき: perl -Mblib=$HOME/src/PDL_IO_Movie movie_writer_compare.pl input.mp4
use strict;
use warnings;
use Getopt::Long;
use File::Path qw(make_path);
use Time::HiRes qw(time);
use PDL;
use PDL::IO::Pic;

my %o = (fps => 30, out => 'movie_compare_out');
GetOptions(\%o, 'fps=f', 'out=s') or die "オプションを確認\n";
my $in = shift @ARGV // die "usage: perl $0 input.mp4 [--fps 30] [--out DIR]\n";
make_path($o{out});
$SIG{PIPE} = "IGNORE";                                              # ffmpeg が先に終わっても、理由を出して次へ進む

sub size_of {
    my ($f) = @_;
    my $s = qx(ffprobe -v error -select_streams v:0 -show_entries stream=width,height,avg_frame_rate,codec_name -of csv=p=0 "$f" 2>/dev/null);
    chomp $s;
    return split /,/, $s;                                            # codec, 幅, 高さ, fps
}
sub read_rgb {
    my ($f) = @_;
    my (undef, $w, $h) = size_of($f);
    return unless $h;
    open(my $p, '-|', 'ffmpeg', '-v', 'error', '-i', $f, '-vf', 'scale=flags=accurate_rnd+full_chroma_int+bicubic', '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-') or die $!;
    binmode $p;
    my $raw = do { local $/; <$p> };
    my $n = int(length($raw) / ($w * $h * 3)) or return;
    my $x = zeroes(byte, 3, $w, $h, $n);
    ${ $x->get_dataref } = $raw;
    $x->upd_data;
    return $x;
}
sub pipe_to {
    my ($x, $f, @enc) = @_;
    my (undef, $w, $h, $n) = $x->dims;
    open(my $p, '|-', 'ffmpeg', '-v', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-s', "${w}x$h", '-r', $o{fps}, '-i', '-', @enc, '-pix_fmt', 'yuv420p', $f) or die "ffmpeg: $!";
    binmode $p;
    for (0 .. $n - 1) { print $p ${ $x->slice(":,:,:,($_)")->sever->get_dataref } or last }
    close $p or die "ffmpeg が失敗した\n";
}
sub cv_to {
    my ($x, $f, $cc) = @_;
    require PDL::OpenCV::Videoio;
    my (undef, $w, $h, $n) = $x->dims;
    my $wr = PDL::OpenCV::VideoWriter->new;
    $wr->open($f, PDL::OpenCV::VideoWriter::fourcc(split //, $cc), $o{fps}, [ $w, $h ], 1) or die "VideoWriter が $cc を開けない\n";
    printf "  (%s の中身: %s)\n", $cc, $wr->getBackendName;
    $wr->write($x->slice("2:0:-1,:,:,($_)")->sever) for 0 .. $n - 1;  # OpenCV は BGR
    $wr->release;
}
sub avf_to {
    my ($x, $f, @opt) = @_;
    require PDL::IO::Movie;
    my $m = PDL::IO::Movie->new($f, fps => $o{fps}, @opt);
    $m->add($x->slice(":,:,:,($_)")) for 0 .. $x->dim(3) - 1;        # 行 0 が上。スライスのまま渡せる
    $m->close;
}
my $x = read_rgb($in) // die "読めない: $in\n";
my (undef, $w, $h, $n) = $x->dims;
print "$in: ${w}x$h、$n コマ、$^O\n";
my @bt709 = qw(-vf scale=out_color_matrix=bt709:flags=accurate_rnd+full_chroma_int+bicubic -colorspace bt709 -color_primaries bt709 -color_trc bt709);
my @m = (['wmpeg',       sub { $x->slice(":,:,-1:0,:")->sever->wmpeg($_[0]) or die "wmpeg が失敗した\n" }],
         ['ffmpeg-x264', sub { pipe_to($x, $_[0], qw(-c:v libx264 -crf 18)) }],
         ['ffmpeg-vt',   sub { pipe_to($x, $_[0], qw(-c:v h264_videotoolbox -q:v 65)) }],
         ['cv-avc1',     sub { cv_to($x, $_[0], 'avc1') }],
         ['cv-mp4v',     sub { cv_to($x, $_[0], 'mp4v') }],
         ['ffmpeg-x264-709', sub { pipe_to($x, $_[0], qw(-c:v libx264 -crf 18), @bt709) }],
         ['ffmpeg-vt-709',   sub { pipe_to($x, $_[0], qw(-c:v h264_videotoolbox -q:v 65), @bt709) }],
         ['ffmpeg-vt-709-q80', sub { pipe_to($x, $_[0], qw(-c:v h264_videotoolbox -q:v 80), @bt709) }],
         map { my ($name, @opt) = @$_; [$name, sub { avf_to($x, $_[0], @opt) }] }
             ['avf-0.5', driver => 'avfoundation', quality => 0.5], ['avf-0.65', driver => 'avfoundation'],
             ['avf-0.8', driver => 'avfoundation', quality => 0.8], ['pipe-nv12', driver => 'ffmpeg']);
my @rows;
for (@m) {
    my ($name, $code) = @$_;
    my $f = "$o{out}/$name.mp4";
    unlink $f;
    my $t0 = time;
    my $ok = eval { $code->($f); 1 };
    my $dt = time - $t0;
    my $y  = $ok && -s $f ? read_rgb($f) : undef;
    if (!defined $y) { push @rows, "| $name | 使えない: " . (($@ || 'ファイルができない') =~ s/\s+at \S+ line.*|\n//sgr) . " | | | | | |\n"; next }
    my ($codec, $yw, $yh, $fps) = size_of($f);
    my ($dx, $dy) = map { int($_ / 2) } $yw - $w, $yh - $h;          # wmpeg は 16 の倍数に縁を足す
    my $k = $n < $y->dim(3) ? $n : $y->dim(3);
    my ($psnr, $bias) = ('-', '-');
    if ($dx >= 0 && $dy >= 0) {
        my ($e, $b) = (0, zeroes(3));
        for my $i (0 .. $k - 1) {
            my $d = $y->slice(sprintf ':,%d:%d,%d:%d,(%d)', $dx, $dx + $w - 1, $dy, $dy + $h - 1, $i)->float - $x->slice(":,:,:,($i)");
            $e += ($d**2)->avg->sclr;
            $b += $d->clump(1, 2)->xchg(0, 1)->average;
        }
        $psnr = sprintf '%.1f', 10 * log(255**2 / ($e / $k + 1e-9)) / log(10);
        $bias = join ' ', map { sprintf '%+.1f', $_ } ($b / $k)->list;
    }
    push @rows, sprintf "| %s | %.1f | %.0f | %s %dx%d %s | %d/%d | %s | %s |\n", $name, $dt / $n * 1e3, (-s $f) / 1024, $codec, $yw, $yh,
        (eval $fps) ? sprintf('%g fps', eval $fps) : $fps, $y->dim(3), $n, $psnr, $bias;
}
print "\n| 方法 | ms/コマ | KB | できたもの | コマ数 | PSNR dB | 偏り |\n|---|---|---|---|---|---|---|\n", @rows;
