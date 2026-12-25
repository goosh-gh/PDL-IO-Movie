use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use PDL;
use PDL::IO::Movie;
use PDL::IO::Movie::FFmpeg;

my $dir = tempdir(CLEANUP => 1);
sub slurp { open my $h, '<:raw', $_[0] or die "$_[0]: $!"; local $/; <$h> }

is_deeply [ map { join '/', PDL::IO::Movie::_fps_fraction($_) } 30, 29.97, 23.976, 59.94, 25, 12.5 ],
    [qw(30000/1000 30000/1001 24000/1001 60000/1001 25000/1000 12500/1000)], 'frame rates';
ok !eval { PDL::IO::Movie->new("$dir/x.mp4", driver => 'none'); 1 }, 'unknown driver';
like $@, qr/unknown driver/, '... message';

my @have = grep { eval { PDL::IO::Movie->new("$dir/x.mp4", driver => $_) } } qw(ffmpeg avfoundation);
diag 'drivers: ', @have ? "@have" : 'none';
is $have[-1], 'avfoundation', 'AVFoundation is there on macOS' if $^O eq 'darwin';
if (@have) { is(PDL::IO::Movie->new("$dir/x.mp4")->driver, $have[0], 'the first available driver is used') }
else       { eval { PDL::IO::Movie->new("$dir/x.mp4") }; like $@, qr/Install ffmpeg/, 'no driver: what to install' }

SKIP: {   # an ffmpeg without libx264 is passed over
    skip 'needs a shell script as a command', 1 if $^O eq 'MSWin32';
    mkdir "$dir/bin";
    open my $s, '>', "$dir/bin/ffmpeg" or die $!;
    print $s "#!/bin/sh\necho ' V....D mpeg4   MPEG-4 part 2'\n";
    close $s;
    chmod 0755, "$dir/bin/ffmpeg";
    local $ENV{PATH} = "$dir/bin";
    eval { PDL::IO::Movie->new("$dir/x.mp4", driver => 'ffmpeg') };
    like $@, qr/no libx264/, 'ffmpeg without libx264';
}

my ($w, $h, $n) = (322, 240, 20);
my $x = zeroes(byte, 3, $w, $h, $n);
$x->slice('(0)') .= xvals($w, $h, $n) * 255 / $w;
$x->slice('(1)') .= yvals($w, $h, $n) * 255 / $h;
$x->slice('(2)') .= zvals($w, $h, $n) * 255 / $n;
my $ffmpeg = PDL::IO::Movie::FFmpeg::command();

for my $driver (@have) {
  subtest $driver => sub {
    my @d = (driver => $driver);
    my $f = "$dir/a b's $driver.mp4";
    my $mov = PDL::IO::Movie->new($f, fps => 30, @d);
    is $mov->add($x->slice(':,:,:,(0)')), $mov, 'add one frame';
    $mov->add($x->slice(':,:,:,1:-1'));
    is $mov->close, $n, 'add several, close returns the number of frames';
    diag "$driver: " . $mov->mode;
    is $mov->close, $n, 'close twice';
    my $bytes = slurp($f);
    is substr($bytes, 4, 4), 'ftyp', 'an mp4 file';
    like $bytes, qr/avc1/, 'H.264';
    ok !eval { $mov->add($x->slice(':,:,:,(0)')); 1 }, 'add after close';

    $mov = PDL::IO::Movie->new($f, fps => 29.97, bitrate => 5e5, @d);
    $mov->add($x);
    is $mov->close, $n, 'replace a file, with a bit rate';
    is $mov->mode, 'bitrate 500000', 'mode';

    my $g = "$dir/$driver.b.mp4";
    { my $m = PDL::IO::Movie->new($g, @d); $m->add($x->slice(':,:,:,0:2')) }
    ok !-e $g || slurp($g) !~ /moov/, 'no close, no movie';

    my $c = "$dir/c.mp4";
    for ([ 'odd width', sub { PDL::IO::Movie->new($c, @d)->add(zeroes(byte, 3, 321, 240)) }, qr/even/ ],
         [ 'float', sub { PDL::IO::Movie->new($c, @d)->add(zeroes(float, 3, 320, 240)) }, qr/byte/ ],
         [ 'other size', sub { my $m = PDL::IO::Movie->new($c, @d); $m->add($x); $m->add(zeroes(byte, 3, 320, 240)) }, qr/320x240/ ],
         [ 'no frames', sub { PDL::IO::Movie->new($c, @d)->close }, qr/no frames/ ],
         [ 'unknown option', sub { PDL::IO::Movie->new($c, foo => 1, @d) }, qr/foo/ ],
         [ 'no such directory', sub { my $m = PDL::IO::Movie->new("$dir/none/c.mp4", @d); $m->add($x); $m->close }, qr/none/ ]) {
        my ($name, $code, $re) = @$_;
        eval { $code->(); 1 };
        like $@, $re, "error: $name";
    }

    SKIP: {
        skip 'reading back needs ffmpeg', 3 if !$ffmpeg;
        my @rgb = ([ 255, 255, 255 ], [ 128, 128, 128 ], [ 0, 0, 0 ], [ 200, 40, 40 ], [ 40, 180, 60 ], [ 40, 70, 200 ]);
        my $bars = pdl(byte, \@rgb)->dummy(1, 40)->sever->reshape(3, 240)->dummy(2, 160)->sever;
        my $m = PDL::IO::Movie->new($g, quality => 0.9, @d);
        $m->add($bars) for 1 .. 10;
        $m->close;
        open my $r, '-|', $ffmpeg, qw(-v error -i), $g, qw(-vf scale=flags=accurate_rnd+full_chroma_int+bicubic -f rawvideo -pix_fmt rgb24 -) or die $!;
        binmode $r;
        my $raw = do { local $/; <$r> };
        is length($raw), 3 * 240 * 160 * 10, 'every frame is read back';
        my $y = zeroes(byte, 3, 240, 160, 10);
        ${ $y->get_dataref } = $raw;
        $y->upd_data;
        my $mid = $y->slice(':,20:-1:40,80,5')->sever->reshape(3, 6)->float;
        cmp_ok +($mid - pdl(\@rgb))->abs->max->sclr, '<=', 4, 'the colours are right' or diag $mid;
        my $info = qx("$ffmpeg" -hide_banner -i "$g" 2>&1);
        like $info, qr/smpte170m|bt470bg/, 'the file says BT.601' or diag $info;
        diag "$driver: ", $info =~ /(Video:.*)/;
    }
  };
}
done_testing;
