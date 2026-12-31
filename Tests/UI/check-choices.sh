#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
# Catch built-in selectors even when the call spans lines. Native menu contents
# live in the shared component. File panels and independent toggles are separate.
find Sources -name '*.swift' -print0 | xargs -0 perl -0777 -ne '
    next if $ARGV eq "Sources/UI/Shared/ChoiceControls.swift";
    s{//[^\n]*}{}g;
    while (/\b(Picker|NSPopUpButton|NSSegmentedControl|NSComboBox|pickerStyle)\b\s*(?=[(<.{])/g) {
        my $line = 1 + (substr($_,0,$-[0]) =~ tr/\n//);
        warn "$ARGV:$line: use Sources/UI/Shared/ChoiceControls.swift instead of $1\n";
        $failed = 1;
    }
    END { exit 1 if $failed }
'
