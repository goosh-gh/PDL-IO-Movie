package PDL::IO::Movie::FFmpeg;
use strict;
use warnings;
use File::Spec;
use File::Temp ();
use IPC::Open3 ();
use PDL::Core ();
use PDL::IO::Movie::Pixels ();

our $VERSION = '0.01';

=encoding utf8

=head1 NAME

PDL::IO::Movie::FFmpeg - write mp4 (H.264) movies with the ffmpeg command

=head1 SYNOPSIS

    use PDL::IO::Movie;
    my $mov = PDL::IO::Movie->new('walk.mp4', driver => 'ffmpeg');

=head1 DESCRIPTION

A driver of L<PDL::IO::Movie>. It looks for C<ffmpeg> in C<PATH> when a movie is
created and passes the frames through a pipe, converted to YCbCr 4:2:0. The encoder is
libx264. C<quality> q becomes the constant rate factor 51 * (1 - q), 18 by default. The
YCbCr matrix is BT.601, and the file says so. An C<ffmpeg> without libx264 is not used.

=cut

sub command {
    my $exe = $^O eq 'MSWin32' ? 'ffmpeg.exe' : 'ffmpeg';
    for my $dir (File::Spec->path) {
        my $f = File::Spec->catfile($dir, $exe);
        return $f if -f $f && -x _;
    }
    return;
}

# the reason why this driver cannot be used, or nothing
my %x264;
sub unavailable {
    my $cmd = command() // return 'ffmpeg is not in PATH';
    $x264{$cmd} //= do {
        my $n = 0;
        if (open my $p, '-|', $cmd, qw(-hide_banner -v error -encoders)) {
            while (my $line = <$p>) { $n = 1 if $line =~ /^\s*V\S*\s+libx264\s/ }
            close $p;
        }
        $n;
    };
    return $x264{$cmd} ? () : "$cmd has no libx264";
}

# file, width, height, num, den, quality => 0..1 | undef, bitrate => bits/s | undef
sub new {
    my ($class, %o) = @_;
    my $cmd = command() // die "PDL::IO::Movie: ffmpeg is not in PATH\n";
    my $self = bless { pid => $$, file => $o{file} }, $class;
    my @rate;
    if (defined $o{bitrate}) {
        @rate = ('-b:v', sprintf('%.0f', $o{bitrate}));
        $self->{mode} = "bitrate $rate[1]";
    } else {
        my $q = $o{quality} // 0.65;
        @rate = ('-crf', sprintf('%.0f', 51 * (1 - $q)));
        $self->{mode} = "quality $q (crf $rate[1])";
    }
    # the tags on both sides, so that ffmpeg has no reason to convert the colours
    my @tag = qw(-color_range tv -colorspace smpte170m -color_primaries bt709 -color_trc bt709);
    my @cmd = ($cmd, qw(-hide_banner -v error -nostdin -y -f rawvideo -pix_fmt nv12), @tag,
        '-s', "$o{width}x$o{height}", '-r', "$o{num}/$o{den}", '-i', '-',
        qw(-an -c:v libx264), @rate, qw(-pix_fmt yuv420p), @tag, '-f', 'mp4', "file:$o{file}");
    $self->{log} = File::Temp->new;
    my $log = '>&' . fileno $self->{log};
    $self->{child} = IPC::Open3::open3(my $in, $log, $log, @cmd);
    binmode $in;
    $self->{in} = $in;
    return $self;
}

sub add {
    my ($self, $frame) = @_;
    $self->{buf} //= PDL->null;
    PDL::IO::Movie::Pixels::rgb_to_nv12($frame, $self->{buf});
    my $ref = $self->{buf}->get_dataref;
    local $SIG{PIPE} = 'IGNORE';                     # ffmpeg may have stopped: report why
    my ($off, $len) = (0, length $$ref);
    while ($off < $len) {
        my $n = syswrite $self->{in}, $$ref, $len - $off, $off;
        if (!defined $n) {
            next if $!{EINTR};
            my $why = "$!";
            $self->_end;
            die "PDL::IO::Movie: $self->{file}: ffmpeg stopped: " . ($self->_messages || $why) . "\n";
        }
        $off += $n;
    }
    return;
}

sub mode { return $_[0]{mode} }

sub _end {
    my ($self) = @_;
    my $child = delete $self->{child} or return 0;
    local ($?, $!);
    close delete $self->{in};
    waitpid $child, 0;
    return $?;
}

sub _messages {
    my ($self) = @_;
    open my $fh, '<', $self->{log}->filename or return '';
    my $s = do { local $/; <$fh> } // '';
    $s =~ s/\s+\z//;
    return $s;
}

sub finish {
    my ($self) = @_;
    return if !$self->{child};
    my $status = $self->_end;
    die "PDL::IO::Movie: $self->{file}: ffmpeg failed: " . ($self->_messages || "status $status") . "\n" if $status;
    return;
}

# a movie that was not closed is removed; a forked child leaves it alone
sub DESTROY {
    my ($self) = @_;
    return if !$self->{child} || $self->{pid} != $$;
    kill 'KILL', $self->{child};
    $self->_end;
    unlink $self->{file} if -f $self->{file};
}

=head1 SEE ALSO

L<PDL::IO::Movie>

=cut

1;
