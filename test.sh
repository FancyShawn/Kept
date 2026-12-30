#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [ -x /Library/Developer/CommandLineTools/usr/bin/swiftc ]; then
    export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi
mkdir -p build
swiftc -D KEPT_TESTING -swift-version 5 -target "$(uname -m)-apple-macosx14.0" Sources/{Model,TrashPurge,ApplePhotos,PhotoAnalysis,Folders,FolderReview,Library,Projects,CaptureDates,Workspace,DeviceMetadata,Policies,ManualSync,AnnualMatching,ArchiveRule,Inventory,AliAPI,AliInventory,Scanner,LocalPreview,LocalOriginal,Storage,ImportBatches,ImportPlan,ImportSummary,ImportWriter,HotSettings,ManagedLibrary,HotAllocator,HotMigration,HotSession,HotExecution,HotProposal,ImportResume,ImportFlow}.swift Tests/*.swift -o build/smoke
build/smoke
