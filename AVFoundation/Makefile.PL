use strict;
use warnings;
use ExtUtils::MakeMaker;

# MakeMaker has no rule for Objective-C
no warnings 'redefine';    # each subdirectory has its own
sub MY::postamble {
    return <<'EOM';

avf_writer$(OBJ_EXT) : avf_writer.m avf_writer.h
	$(CC) -c $(CCFLAGS) $(OPTIMIZE) -fobjc-arc -o $@ avf_writer.m
EOM
}

WriteMakefile(
    NAME         => 'PDL::IO::Movie::AVFoundation',
    VERSION_FROM => 'AVFoundation.pm',
    OBJECT       => 'AVFoundation$(OBJ_EXT) avf_writer$(OBJ_EXT)',
    # OTHERLDFLAGS is added to LDDLFLAGS; passing LDDLFLAGS itself would replace the defaults
    dynamic_lib  => {
        OTHERLDFLAGS => join ' ', map "-framework $_", qw(Foundation AVFoundation CoreMedia CoreVideo),
    },
    clean        => { FILES => 'avf_writer$(OBJ_EXT)' },
);
