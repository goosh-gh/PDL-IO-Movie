use strict;
use warnings;
use ExtUtils::MakeMaker;
use File::Spec;
use PDL::Core::Dev;

# Pixels (PDL::PP) is built everywhere, AVFoundation (Objective-C) on macOS only.
# The ffmpeg driver looks for the command at run time.
my @dir = ('Pixels', $^O eq 'darwin' ? 'AVFoundation' : ());
if ($^O ne 'darwin' && !grep { -x File::Spec->catfile($_, 'ffmpeg') } File::Spec->path) {
    print "Note: ffmpeg is not in PATH. PDL::IO::Movie needs it to write movies on this system.\n",
          "It can be installed later, for example with 'sudo apt install ffmpeg'.\n";
}

# registers the methods for help and apropos in the PDL shell (PDL 2.105 or later)
{
    package MY;
    no warnings 'redefine';    # each subdirectory has its own
    sub postamble { PDL::Core::Dev->can('pdldoc_add') ? PDL::Core::Dev::pdldoc_add() : '' }
}

WriteMakefile(
    NAME             => 'PDL::IO::Movie',
    VERSION_FROM     => 'lib/PDL/IO/Movie.pm',
    ABSTRACT_FROM    => 'lib/PDL/IO/Movie.pm',
    AUTHOR           => 'goosh_cpan <goosh@cpan.org>',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.016',
    DIR              => \@dir,
    CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => 0, 'PDL' => '2.096' },
    PREREQ_PM          => { 'PDL' => '2.096', 'File::Temp' => 0, 'IPC::Open3' => 0 },
    TEST_REQUIRES      => { 'Test::More' => '0.96' },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/goosh-gh/PDL-IO-Movie.git',
                web  => 'https://github.com/goosh-gh/PDL-IO-Movie',
            },
            bugtracker => { web => 'https://github.com/goosh-gh/PDL-IO-Movie/issues' },
        },
    },
    dist  => { PREOP => '$(PERLRUNINST) -MPDL::Core::Dev -e pdlpp_mkgen $(DISTVNAME)' },
    clean => { FILES => 'PDL-IO-Movie-*' },
);
