import SwiftUI

// Expanding this panel only reads the catalog. A verified copy is evidence
// from the last check, not a promise that the volume is mounted right now.
struct OriginalGaps:View {
    @ObservedObject var m:Model
    let group:StorageGroup
    let gap:BackupGap

    var body:some View {
        let items = m.all.filter { BackupGap($0,in:group,year:m.current) == gap }
        if !items.isEmpty {
            Group {
                if items.count > 3 {
                    KeptScrollView { rows(items) }.frame(height:234)
                } else {
                    rows(items)
                }
            }.padding(.horizontal,18)
                .background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
                .id(gap)
        }
    }

    private func rows(_ items:[Asset]) -> some View {
        LazyVStack(spacing:0) {
            ForEach(items) { asset in
                if asset.id != items.first?.id { Divider() }
                let issue = OriginalIssue(asset:asset,group:group,gap:gap,catalog:m.cat,disks:m.disks)
                HStack(spacing:16) {
                    VStack(alignment:.leading,spacing:5) {
                        HStack(spacing:10) {
                            Text(asset.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                .textSelection(.enabled).help(asset.name)
                            Text(issue.reason).font(KeptUI.caption).foregroundStyle(gap == .listed ? Color.muted : Color.warn)
                                .lineLimit(1).truncationMode(.middle).help(issue.reason)
                        }
                        Text(issue.action).font(.callout).foregroundStyle(Color.muted)
                            .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    Button("在图库查看") {
                        m.showCollection(SmartCollection(section:"存储管理",title:"原件核对",reason:issue.reason,items:[asset]),storage:true)
                        m.selected = asset.id
                    }.foregroundStyle(Color.accentInk).fixedSize()
                    if issue.offerImport {
                        Button("从文件夹导入") { m.importing = true }.buttonStyle(ActionStyle()).fixedSize()
                            .help("选择取回的文件所在的文件夹，预览后只勾选需要的素材。")
                    }
                }.padding(.vertical,14)
            }
        }
    }
}

private struct OriginalIssue {
    let reason:String
    let action:String
    var offerImport = false

    init(asset:Asset,group:StorageGroup,gap:BackupGap,catalog:Catalog,disks:[MountedDisk]) {
        if asset.conflict {
            reason = "版本有冲突"
            action = "请先在图库的「存储位置」核对各版本，保留原文件。"
            return
        }
        if gap == .listed, let hit = asset.inventoryHits[group.id] {
            reason = "仅匹配文件名和大小"
            action = "请接入「\(hit.name)」并重新核对文件内容，确认原件是否完整。"
            return
        }
        let copies = asset.locations.filter { !asset.releasedIDs.contains($0.source.id) }
        let required = asset.files.filter { group.requireXMP || $0.ext != "XMP" }
        let verified = copies.filter { $0.source.verifiedIndex && $0.source.activeManual(asset.year) == nil }
        let local = verified.filter { $0.source.groupID == group.id }
        if let best = local.max(by:{ $0.copy.files.count < $1.copy.files.count }) {
            let missing = required.filter { part in !best.copy.files.contains { $0.hash == part.hash } }
            let files = missing.map(\.name).joined(separator:"、")
            reason = "「\(best.source.displayName)」缺少" + (files.isEmpty ? best.copy.missingLivePart ?? "配套文件" : " "+files)
            if let state = catalog.diskMatch(best.source,in:disks), state != .matched {
                action = "请先接回并核对原硬盘，再将原片和配套文件放在同一文件夹中导入。"
                return
            }
        } else {
            let status = asset.copyProtection
            if gap == .missing && (status == .single || status == .oneVerified) {
                reason = status.rawValue
            } else {
                reason = gap == .missing ? "本地未找到原件" : "本地原件尚未核实"
            }
        }

        if let source = verified.first(where:{ location in
            location.source.groupID != group.id && location.copy.missingLivePart == nil &&
                required.allSatisfy { part in location.copy.files.contains { $0.hash == part.hash } }
        })?.source {
            if gap == .unknown {
                action = "上次在「\(source.displayName)」找到完整副本。先核对本地，若确实缺失，再取回并导入。"
            } else if required.count == 1 {
                action = "上次在「\(source.displayName)」找到原件。请先复制到本地文件夹，再导入。"
            } else {
                action = "上次在「\(source.displayName)」找到完整副本。请取回原片和配套文件，放在同一文件夹中导入。"
            }
            offerImport = true
        } else if let hit = asset.inventoryHits.values.first {
            action = "「\(hit.name)」的清单中有同名文件，请先核对备份内容，再取回原件。"
        } else if gap == .unknown {
            action = "请先接入保存原件的硬盘，在图库的「存储位置」核对文件。"
        } else {
            action = required.count == 1 && required.first?.liveID == nil
                ? "尚未找到完整副本。请从拍摄设备或备份找回原件，再导入。"
                : "尚未找到完整副本。请从拍摄设备或备份找回原片和配套文件，一起导入。"
            offerImport = true
        }
    }
}
