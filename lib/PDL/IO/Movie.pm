package PDL::IO::Movie;
use strict;
use warnings;
use Carp;
use PDL::Core ();
use Scalar::Util qw(blessed);

our $VERSION = '0.01';

# in the order of preference
my @DRIVER = ([ ffmpeg => 'PDL::IO::Movie::FFmpeg' ], [ avfoundation => 'PDL::IO::Movie::AVFoundation' ]);

=encoding utf8

=head1 NAME

PDL::IO::Movie - write a movie frame by frame from PDL

=head1 SYNOPSIS

    use PDL;
    use PDL::IO::Movie;

    my $mov = PDL::IO::Movie->new('walk.mp4', fps => 30);
    $mov->add($frame) for ...;     # byte (3, width, height), RGB, row 0 at the top
    $mov->close;

=head1 DESCRIPTION

Writes H.264 mp4 files. Frames are encoded as they are added. The work is done by the
first of these drivers that is available when the movie is created:

=over 4

=item ffmpeg

L<PDL::IO::Movie::FFmpeg>, when the C<ffmpeg> command is in C<PATH> and has libx264.

=item avfoundation

L<PDL::IO::Movie::AVFoundation>, on macOS. Nothing else has to be installed.

=back

The RGB values are converted to YCbCr 4:2:0 with the matrix of BT.601, and the file says
so. A reader that ignores this tag and always takes BT.601, such as the VideoCapture of
OpenCV before 4.13, gets the right colours too.

=head1 METHODS

=head2 new

=for ref

Start a movie: file name, frame rate and quality

    my $mov = PDL::IO::Movie->new($file, %options);

An existing file is replaced when the first frame is added. Options:

=over 4

=item fps

Frames per second, 30 by default. 29.97, 23.976 and 59.94 are written as
30000/1001, 24000/1001 and 60000/1001.

=item quality

0 to 1, 0.65 by default. The same number gives different pictures and file sizes with
different drivers.

=item bitrate

Average bit rate in bits per second, instead of C<quality>.

=item driver

C<ffmpeg> or C<avfoundation>, instead of the first available one.

=back

=cut

sub new {
    my ($class, $file, %o) = @_;
    croak "usage: PDL::IO::Movie->new(\$file, fps => 30)" if !defined $file || !length $file;
    my $fps = delete $o{fps} // 30;
    croak "fps must be a positive number" if $fps !~ /^[\d.]+(?:e[-+]?\d+)?$/i || $fps <= 0 || $fps > 1000;
    croak "give quality or bitrate, not both" if defined $o{quality} && defined $o{bitrate};
    croak "quality must be between 0 and 1"
        if defined $o{quality} && !($o{quality} >= 0 && $o{quality} <= 1);
    croak "bitrate must be positive" if defined $o{bitrate} && !($o{bitrate} > 0);
    my $self = bless { file => $file, n => 0 }, $class;
    @$self{qw(num den)} = _fps_fraction($fps);
    @$self{qw(quality bitrate)} = delete @o{qw(quality bitrate)};
    my $want = delete $o{driver};
    croak "unknown option: " . join(', ', sort keys %o) if %o;
    @$self{qw(driver_name class)} = _pick($want);
    return $self;
}

sub _pick {
    my ($want) = @_;
    my @d = grep { !defined $want || $_->[0] eq $want } @DRIVER;
    croak "unknown driver $want, not one of " . join(', ', map { $_->[0] } @DRIVER) if !@d;
    my @why;
    for my $d (@d) {
        my ($name, $class) = @$d;
        my $path = "$class.pm" =~ s{::}{/}gr;
        my $why;
        if (eval { local $SIG{__DIE__}; require $path; $why = $class->unavailable; 1 }) {
            return ($name, $class) if !defined $why;
            push @why, $why;
            next;
        }
        # not installed is normal; installed but broken is worth knowing
        carp "driver $name: $@" if $@ !~ /^Can't locate \Q$path\E/;
    }
    croak join ': ', "driver $want is not available", @why if defined $want;
    croak join('; ', 'no way to write a movie was found', @why) . ". Install ffmpeg, for example with "
        . "'sudo apt install ffmpeg' (Debian, Ubuntu) or 'sudo port install ffmpeg' (MacPorts)";
}

sub _fps_fraction {
    my ($fps) = @_;
    my $n = sprintf '%.0f', $fps * 1.001;
    return ($n * 1000, 1001) if $n >= 20 && abs($n / 1.001 - $fps) < 0.004;
    return (sprintf('%.0f', $fps * 1000), 1000);
}

=head2 add

=for ref

Add one or more RGB frames to a movie

    $mov->add($frame);

Adds one frame, a byte ndarray of dims (3, width, height), or several, of dims
(3, width, height, n). Row 0 is the top of the picture. The first frame sets the size of
the movie. Width and height must be even. Returns the object.

=cut

sub add {
    my ($self, $x) = @_;
    croak "the movie is closed" if $self->{closed};
    croak "add needs a byte ndarray (3, width, height)"
        if !blessed($x) || !$x->isa('PDL') || $x->type ne 'byte' || $x->ndims < 3 || $x->ndims > 4 || $x->dim(0) != 3;
    my (undef, $w, $h, $n) = $x->dims;
    if (!$self->{driver}) {
        croak "width and height must be even (H.264), not ${w}x$h" if !$w || !$h || $w % 2 || $h % 2;
        $self->{driver} = $self->{class}->new(
            width => $w, height => $h, map { $_ => $self->{$_} } qw(file num den quality bitrate));
        @$self{qw(w h)} = ($w, $h);
    }
    croak "the frame is ${w}x$h, the movie $self->{w}x$self->{h}" if $w != $self->{w} || $h != $self->{h};
    for my $i (defined $n ? 0 .. $n - 1 : undef) {
        $self->{driver}->add(defined $i ? $x->slice(":,:,:,($i)") : $x);
        $self->{n}++;
    }
    return $self;
}

=head2 close

=for ref

Finish the movie file

    $mov->close;

Finishes the file. Returns the number of frames. A movie without C<close> is discarded.

=cut

sub close {
    my ($self) = @_;
    return $self->{n} if $self->{closed}++;
    croak "no frames were added to $self->{file}" if !$self->{driver};
    $self->{driver}->finish;
    return $self->{n};
}

=head2 driver

=for ref

The name of the driver that writes the movie

The name of the driver in use, C<ffmpeg> or C<avfoundation>.

=cut

sub driver { return $_[0]{driver_name} }

=head2 mode

=for ref

The quality or bit rate that the encoder was asked for

How the encoder was asked to compress, for example C<quality 0.65>. Known after the
first frame.

=cut

sub mode { my ($self) = @_; return $self->{driver} && $self->{driver}->mode }

=head1 SEE ALSO

L<PDL::IO::Pic> (C<wmpeg>), L<PDL::OpenCV::Videoio>

=cut

1;
