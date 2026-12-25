#!/usr/bin/env perl
# movie_rewrite_generations.pl
#
# 動画を PDL::OpenCV の VideoCapture で読み、書き直し、それをまた読む、を繰り返して、画素がどれだけ変わるかを測る。
# できた動画は姿勢推定(PDL-ML-PoseEstimation の pdl_rtmw_wholebody_video_pipeline.pl)にかけて、座標への影響も調べられる。
#
# 書き方は 2 通りを比べる:
#   movie     PDL::IO::Movie(BT.601 で変換し、BT.601 と明記)
#   tag709    ffmpeg で BT.709 に変換し、BT.709 と明記。規格の指定を見ない OpenCV(4.12 まで)で読むと、書き直すたびに色がずれる
# 出すもの: 元のコマとの PSNR、R G B の差の平均(偏り)、差の絶対値の平均。--out のフォルダに 書き方_回数.mp4 を残す。
#
# 使い方: perl -Mblib tools/movie_rewrite_generations.pl walk.mp4 [--gen 1,2,5,10] [--out DIR] [--driver avfoundation]
use strict;
use warnings;
use Getopt::Long;
use File::Path qw(make_path);
use PDL;
use PDL::OpenCV::Videoio ();
use PDL::IO::Movie;

my %o = (gen => '1,2,5,10', out => 'movie_generations_out');
GetOptions(\%o, 'gen=s', 'out=s', 'driver=s') or die "オプションを確認\n";
my $in = shift @ARGV // die "usage: perl $0 input.mp4 [--gen 1,2,5,10] [--out DIR]\n";
my %keep = map { $_ => 1 } split /,/, $o{gen};
my ($last) = sort { $b <=> $a } keys %keep;
make_path($o{out});
$SIG{PIPE} = 'IGNORE';

# 全コマを (3, 幅, 高さ, コマ) の RGB で返す
sub read_movie {
    my ($f) = @_;
    my $vc = PDL::OpenCV::VideoCapture->new;
    $vc->open($f) or die "読めない: $f\n";
    my $v   = $vc->get(PDL::OpenCV::Videoio::CAP_PROP_FPS());
    my $fps = ref $v ? $v->sclr : $v;
    my @x;
    while (1) {
        my ($bgr, $ok) = $vc->read;
        last if !$ok;
        push @x, $bgr->slice('2:0:-1')->sever;
    }
    die "コマが無い: $f\n" if !@x;
    return (cat(@x), $fps);
}
my ($src, $fps) = read_movie($in);
my (undef, $w, $h, $n) = $src->dims;
$fps = sprintf '%.3f', $fps;

my %write = (
    movie => sub {
        my ($x, $f) = @_;
        my $m = PDL::IO::Movie->new($f, fps => $fps, $o{driver} ? (driver => $o{driver}) : ());
        $m->add($x);
        $m->close;
        return $m->driver . ', ' . $m->mode;
    },
    tag709 => sub {
        my ($x, $f) = @_;
        open(my $p, '|-', qw(ffmpeg -v error -y -f rawvideo -pix_fmt rgb24 -s), "${w}x$h", '-r', $fps, qw(-i - -c:v libx264 -crf 18
            -pix_fmt yuv420p -vf scale=out_color_matrix=bt709:flags=accurate_rnd+full_chroma_int+bicubic
            -colorspace bt709 -color_primaries bt709 -color_trc bt709), $f) or die "ffmpeg: $!";
        binmode $p;
        print $p ${ $x->slice(":,:,:,($_)")->sever->get_dataref } or last for 0 .. $n - 1;
        close $p or die "ffmpeg が失敗した\n";
        return 'ffmpeg, crf 18';
    });

print "$in: ${w}x$h、$n コマ、$fps fps\n\n| 書き方 | 回数 | PSNR dB | 偏り R G B | 差の絶対値の平均 | ファイル |\n|---|---|---|---|---|---|\n";
for my $how (qw(movie tag709)) {
    my $x = $src;
    for my $g (1 .. $last) {
        my $f = sprintf '%s/%s_%02d.mp4', $o{out}, $how, $g;
        my $mode = eval { $write{$how}->($x, $f) } // do { print "| $how | $g | 使えない: ", $@ =~ s/\n.*//sr, " | | | |\n"; last };
        ($x) = read_movie($f);
        die "コマ数が変わった: $f\n" if $x->dim(3) != $n;
        if (!$keep{$g}) { unlink $f; next }
        my ($sq, $bias, $abs) = (0, zeroes(3), 0);
        for my $i (0 .. $n - 1) {                                    # 1 コマずつ(全部を float にするとメモリを使いすぎる)
            my $d = $x->slice(":,:,:,($i)")->float - $src->slice(":,:,:,($i)");
            $sq   += ($d**2)->avg->sclr / $n;
            $abs  += $d->abs->avg->sclr / $n;
            $bias += $d->clump(1, 2)->xchg(0, 1)->average / $n;
        }
        printf "| %s(%s) | %d | %.1f | %s | %.2f | %s |\n", $how, $mode, $g, 10 * log(255**2 / ($sq + 1e-9)) / log(10),
            join(' ', map { sprintf '%+.1f', $_ } $bias->list), $abs, $f;
    }
}

# 規格の指定を見る OpenCV かどうかを、色の板で確かめる
{
    my @rgb = ([ 200, 40, 40 ], [ 40, 180, 60 ], [ 40, 70, 200 ]);
    my $bars = pdl(byte, \@rgb)->dummy(1, int($w / 6) * 2)->sever->reshape(3, int($w / 6) * 6);
    my $img = zeroes(byte, 3, $w, $h);
    $img->slice([], [ 0, $bars->dim(1) - 1 ]) .= $bars->dummy(2, 1);
    print "\n| 色の板 | ", join(' | ', map { "@$_" } @rgb), " |\n|---|---|---|---|\n";
    for my $how (qw(movie tag709)) {
        my $f = "$o{out}/bars_$how.mp4";
        eval { $write{$how}->($img->dummy(3, $n)->sever, $f); 1 } or next;
        my ($y) = read_movie($f);
        print "| $how | ", join(' | ', map { my $k = $_; join ' ', $y->slice(sprintf ':,(%d),(%d),(1)', (2 * $k + 1) * int($w / 6), $h / 2)->list } 0 .. 2), " |\n";
    }
}
