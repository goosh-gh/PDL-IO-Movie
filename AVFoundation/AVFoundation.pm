package PDL::IO::Movie::AVFoundation;
use strict;
use warnings;
use PDL::IO::Movie::Pixels ();

our $VERSION = '0.01';
require XSLoader;
XSLoader::load(__PACKAGE__, $VERSION);

=encoding utf8

=head1 NAME

PDL::IO::Movie::AVFoundation - write mp4 (H.264) movies with the AVFoundation framework of macOS

=head1 SYNOPSIS

    use PDL::IO::Movie;
    my $mov = PDL::IO::Movie->new('walk.mp4', driver => 'avfoundation');

=head1 DESCRIPTION

A driver of L<PDL::IO::Movie>, built on macOS only. It uses only frameworks that are
part of macOS. The frames are converted to YCbCr 4:2:0 straight into the memory of the
encoder's own pixel buffer. The YCbCr matrix is BT.601,
and the file says so.

Encoders without a constant quality mode for H.264 get a bit rate instead when neither
C<quality> nor C<bitrate> was given. An explicit C<quality> is an error on them.

=cut

sub unavailable { return }

# file, width, height, num, den, quality => 0..1 | undef, bitrate => bits/s | undef
sub new {
    my ($class, %o) = @_;
    my $self = bless { pid => $$ }, $class;
    my $rate = $o{bitrate} // int(0.15 * $o{width} * $o{height} * $o{num} / $o{den});
    my @a = @o{qw(file width height num den)};
    if (!defined $o{bitrate}) {
        my $q = $o{quality} // 0.65;
        $self->{mode} = "quality $q";
        return $self if $self->{handle} = eval { _open(@a, $q, 0) };
        my $e = $@;
        die $e if defined $o{quality} || $e !~ /property Quality/i;
    }
    $self->{handle} = _open(@a, -1, $rate);
    $self->{mode} = "bitrate $rate";
    return $self;
}

sub add {
    my ($self, $frame) = @_;
    PDL::IO::Movie::Pixels::_rgb_to_nv12_at($frame, _frame_begin($self->{handle}));
    _frame_end($self->{handle});
    return;
}

sub mode { return $_[0]{mode} }

sub finish {
    my ($self) = @_;
    my $h = delete $self->{handle} or return;
    my $ok = eval { _finish($h); 1 };
    my $e = $@;
    _free($h);
    die $e if !$ok;
    return;
}

# a movie that was not closed is cancelled; a forked child leaves it alone
sub DESTROY {
    my ($self) = @_;
    _free(delete $self->{handle}) if $self->{handle} && $self->{pid} == $$;
}

=head1 SEE ALSO

L<PDL::IO::Movie>

=cut

1;
