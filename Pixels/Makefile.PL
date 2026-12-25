use strict;
use warnings;
use ExtUtils::MakeMaker;
use PDL::Core::Dev;

my $package = [ 'Pixels.pd', 'Pixels', 'PDL::IO::Movie::Pixels', undef, 1 ];
no warnings 'redefine';    # each subdirectory has its own
sub MY::postamble { return pdlpp_postamble($package) }
WriteMakefile(pdlpp_stdargs($package), VERSION_FROM => '../lib/PDL/IO/Movie.pm');
