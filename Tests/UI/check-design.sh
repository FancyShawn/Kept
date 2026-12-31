#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."

# Fail early on common regressions. Keep the two specialist checks in test.sh.
# Fixed RGB artwork (metal devices, service logos and photo overlay swatches)
# is allowed only in the named illustration files below.
find Sources -name '*.swift' -print0 | xargs -0 perl -0777 -ne '
    s{//[^\n]*}{}g;
    my @rules = (
        [qr/\.buttonStyle\s*\(\s*\.bordered(?:Prominent)?\b/, "use ActionStyle or IconActionStyle"],
        [qr/\.font\s*\(\s*\.system\s*\(\s*size\s*:\s*24\b/, "use KeptUI.title"],
        [qr/\bstruct\s+(?:Demo|Personal|Sample)(?:Gallery|Sidebar|StorageCenter|SmartGallery|ImportCenter|RootView|LibrarySettings|Inspector|TrashBrowser|PreviewPanel)\b/, "use the shared library view"]
    );
    if ($ARGV !~ m{^Sources/UI/(?:Shared/Appearance|Storage/DeviceStorage|Backup/BackupSetup|Import/ImportDistribution)\.swift$}) {
        push @rules, [qr/\bColor\s*\(\s*(?:red|white|nsColor)\s*:/,"define adaptive colors in Appearance.swift"];
    }
    for my $rule (@rules) {
        my ($pattern,$message) = @$rule;
        while (/$pattern/g) {
            my $line = 1 + (substr($_,0,$-[0]) =~ tr/\n//);
            warn "$ARGV:$line: $message\n";
            $failed = 1;
        }
    }
    END { exit 1 if $failed }
'
