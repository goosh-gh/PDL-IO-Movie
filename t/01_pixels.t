use strict;
use warnings;
use Test::More;
use PDL;
use PDL::IO::Movie::Pixels;

my ($w, $h) = (322, 240);
my $x = zeroes(byte, 3, $w, $h, 2);
$x->slice('(0)') .= xvals($w, $h, 2) * 255 / $w;
$x->slice('(1)') .= yvals($w, $h, 2) * 255 / $h;
$x->slice('(2)') .= (xvals($w, $h, 2) * 7 + yvals($w, $h, 2) * 3 + 90 * zvals($w, $h, 2)) % 256;

sub mean22 { my ($q) = @_; $q = ($q->slice('0:-1:2') + $q->slice('1:-1:2')) / 2; return ($q->slice(':,0:-1:2') + $q->slice(':,1:-1:2')) / 2 }

for my $case ([ 'contiguous', $x->slice(':,:,:,(1)')->sever ], [ 'slice', $x->slice(':,:,:,(1)') ],
              [ 'reversed', $x->slice('-1:0,-1:0,-1:0,(1)') ]) {
    my ($name, $f) = @$case;
    my $nv = rgb_to_nv12($f);
    is_deeply [ $nv->dims ], [ $w, $h * 3 / 2 ], "$name: dims";
    my ($r, $g, $b) = map { $f->slice("($_)")->double } 0 .. 2;
    my $l = .299 * $r + .587 * $g + .114 * $b;
    my @d = map { $_->abs->max->sclr }
        $nv->slice([], [ 0, $h - 1 ]) - (16 + 219 / 255 * $l),
        $nv->slice('0:-1:2', [ $h, -1 ]) - (128 + 224 / 255 * mean22(($b - $l) / 1.772)),
        $nv->slice('1:-1:2', [ $h, -1 ]) - (128 + 224 / 255 * mean22(($r - $l) / 1.402));
    ok !(grep { $_ > 0.51 } @d), "$name: the rounded formula" or diag "@d";

    # the same into rows with padding, as in the buffers of an encoder
    my ($ys, $cs) = ($w + 30, $w + 14);
    my ($yb, $cb) = (zeroes(byte, $ys, $h), zeroes(byte, $cs, $h / 2));
    PDL::IO::Movie::Pixels::_rgb_to_nv12_at($f, map { unpack('J', pack 'P', ${ $_->[0]->get_dataref }), $_->[1] } [ $yb, $ys ], [ $cb, $cs ]);
    ok all($yb->slice([ 0, $w - 1 ])->glue(1, $cb->slice([ 0, $w - 1 ])) == $nv), "$name: padded rows";
    ok all($yb->slice([ $w, -1 ]) == 0) && all($cb->slice([ $w, -1 ]) == 0), "$name: padding is not touched";
}
is rgb_to_nv12($x)->dim(2), 2, 'broadcast over frames';
my $white = rgb_to_nv12(zeroes(byte, 3, 2, 2) + 255);
is_deeply [ $white->list ], [ (235) x 4, 128, 128 ], 'white is 235 128 128';
ok !eval { rgb_to_nv12(zeroes(byte, 3, 3, 2)); 1 }, 'odd width';
done_testing;
