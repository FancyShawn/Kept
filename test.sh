#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bash Tests/UI/check-choices.sh
bash Tests/UI/check-scrollbars.sh
bash Tests/UI/check-design.sh
if [ -x /Library/Developer/CommandLineTools/usr/bin/swiftc ]; then
    export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi
mkdir -p build
swiftc -j 4 -D KEPT_TESTING -swift-version 5 -target "$(uname -m)-apple-macosx14.0" Sources/{Experience,BackupQueue,NASReconnect,BackupWriter,Usage,Model,MacModel,TrashPurge,NASCleanup,ApplePhotos,PhotoAnalysis,GallerySearch,GalleryPresentation,StoragePresentation,PhotoRelations,CaptureRepair,MediaInsights,SmartCollections,SmartCleanup,CleanupEstimate,CleanupDemo,StorageInsights,Folders,FolderReview,Library,Projects,ProjectArchive,ProjectBackup,FolderMetadata,CaptureDates,Workspace,DeviceMetadata,Policies,ManualSync,AnnualMatching,ArchiveRule,Inventory,AliAPI,AliInventory,Scanner,LocalPreview,VideoStrip,LocalOriginal,OriginalExport,Storage,ImportBatches,ImportPlan,ImportSummary,ImportWriter,HotSettings,ManagedLibrary,HotAllocator,HotMigration,HotSession,HotExecution,HotProposal,ImportResume,ImportFlow}.swift Tests/*.swift -o build/smoke
build/smoke
