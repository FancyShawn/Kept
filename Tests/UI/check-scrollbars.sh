#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
find Sources -name '*.swift' -print0 | xargs -0 perl -0777 -ne '
    next if $ARGV eq "Sources/UI/Shared/KeptScrollView.swift";
    s{//[^\n]*}{}g;
    while (/\b(ScrollView|NSScrollView|NSScroller|scrollIndicators|showsIndicators|scrollerStyle)\b\s*(?=[(<.{:=])/g) {
        my $line = 1 + (substr($_,0,$-[0]) =~ tr/\n//);
        warn "$ARGV:$line: use KeptScrollView instead of $1\n";
        $failed = 1;
    }
    END { exit 1 if $failed }
'
