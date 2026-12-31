import SwiftUI

struct StorageSafetyBanner:View {
    @ObservedObject var m:Model
    var compact = false
    let open:() -> Void
    @State private var previews = [NSImage]()

    private func summary(_ report:StorageSafety) -> String {
        if report.risks.count == 1, let risk = report.risks.first {
            switch risk {
            case .local: return "只在本机或移动硬盘上核实到完整文件，建议另存一份。"
            case .backup: return "只在备份中核实到完整文件，可取回本机或移动硬盘。"
            case .missing: return "上次检查未找到原件，请核对文件位置。"
            case .review: return "现有记录不足以确认两份完整文件，查看原因和处理建议。"
            }
        }
        return report.risks.map { "\($0.rawValue) \(report.groups[$0]?.count ?? 0) 项" }.joined(separator:"  ·  ")
    }

    var body:some View {
        let report = m.storageSafety
        let examples = report.examples
        Button(action:open) {
            HStack(spacing:18) {
                HStack(spacing:-14) {
                    if previews.isEmpty {
                        Image(systemName:"exclamationmark.shield").font(.system(size:31,weight:.medium))
                            .foregroundStyle(Color.warn).frame(width:42,height:50)
                    }
                    ForEach(previews.indices,id:\.self) { index in
                        Image(nsImage:previews[index]).resizable().scaledToFill()
                            .frame(width:44,height:44)
                            .clipShape(RoundedRectangle(cornerRadius:KeptUI.photoRadius))
                            .overlay { RoundedRectangle(cornerRadius:KeptUI.photoRadius).strokeBorder(Color.shelf,lineWidth:1.5) }
                    }
                }.accessibilityHidden(true)
                .task(id:examples.map(\.id)+[String(m.previewRevision)]) {
                    previews = examples.compactMap { MediaFrame.poster($0,store:m.store) }
                }
                VStack(alignment:.leading,spacing:5) {
                    Text("\(report.count) 项"+(report.onlyCopies ? "只核实到一份" : "需要核对"))
                        .font(KeptUI.section).monospacedDigit()
                    Text(summary(report)).font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                }
                Spacer(minLength:0)
                HStack(spacing:6) {
                    Text("查看这 \(report.count) 项")
                    Image(systemName:"chevron.right").font(.caption.bold())
                }.fontWeight(.medium).foregroundStyle(Color.ink).fixedSize()
                    .padding(.horizontal,13).frame(height:KeptUI.controlHeight)
                    .background(Color.surface,in:RoundedRectangle(cornerRadius:KeptUI.controlRadius))
            }.padding(.horizontal,18).padding(.vertical,compact ? 10 : 14).frame(minHeight:compact ? 72 : 84)
                .background(Color.warn.opacity(0.07),in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("storage.review")
    }
}

struct DailyScopeButton:View {
    @ObservedObject var m:Model
    let group:StorageGroup
    @State private var showing = false
    private var policy:String {
        if group.scope == .recent { return "近 \(group.years) 年" }
        return group.rangeLabel
    }
    var body:some View {
        let records = RecordedOriginalYears(m.all,group:group.id)
        Button { showing = true } label:{
            HStack(spacing:7) {
                Text(records.years.isEmpty ? records.label : "上次记录 "+records.label)
                    .monospacedDigit().lineLimit(1)
                Text("保留规则 · "+policy).padding(.horizontal,8).padding(.vertical,4)
                    .background(Color.surface,in:RoundedRectangle(cornerRadius:6))
                Image(systemName:"chevron.down").font(.system(size:10,weight:.medium))
            }.font(KeptUI.caption).foregroundStyle(Color.muted)
                .frame(height:28).contentShape(Rectangle())
        }.help("按上次记录查看原件年份、较早的原件和保留规则")
            .popover(isPresented:$showing,arrowEdge:.bottom) { rules(records) }
    }

    private func rules(_ records:RecordedOriginalYears) -> some View {
        let earlier = EarlierOriginals(m.all,group:group,year:m.current)
        return VStack(alignment:.leading,spacing:13) {
            Text("原件年份 · 上次记录").font(KeptUI.section)
            Text(records.fullLabel).fontWeight(.medium)
            if records.undated > 0 { Text("\(records.undated) 项拍摄年份待确认").foregroundStyle(Color.warn) }
            Text("包括离线盘的上次记录。Apple 照片由原图库管理，未计入这里的年份。")
                .font(KeptUI.caption).foregroundStyle(Color.muted)
            Divider()
            Text("保留规则 · "+group.summary(m.current)).fontWeight(.medium)
            Text(m.cat.storagePreferences?.diskIDs.isEmpty == true ? "范围内的原件由这台 Mac 保留一份。" :
                "范围内的原件由 Mac 和移动硬盘合计保留一份。")
            if group.scope == .recent {
                Text("相册要求保留的原件和日期待确认的素材也会计入。跨年不会自动移动或删除文件。")
                    .foregroundStyle(Color.muted)
                Divider()
                Text("\(String(m.current-group.years)) 年及以前 · 按上次记录").fontWeight(.medium)
                HStack { Label("本机",systemImage:MacModel.current.symbol); Spacer(); Text("\(earlier.onMac) 项") }
                HStack { Label("移动硬盘",systemImage:"externaldrive"); Spacer(); Text("\(earlier.onDisk) 项") }
                Text("同一项原件可能存放在两处。是否可以迁移，请在存储设置中预览。")
                    .font(.callout).foregroundStyle(Color.muted)
            }
            HStack {
                if !earlier.items.isEmpty {
                    Button("查看较早的原件") {
                        showing = false
                        m.showCollection(SmartCollection(section:"存储管理",title:"较早的原件",reason:"本机和移动硬盘上的较早原件，按素材去重",items:earlier.items),storage:true)
                    }.foregroundStyle(Color.accentInk)
                }
                Spacer()
                if m.cat.storagePreferences != nil {
                    Button("调整范围") { showing = false; m.settingsPage = .storage }.buttonStyle(ActionStyle())
                }
            }
        }.fixedSize(horizontal:false,vertical:true).frame(width:336).padding(20).buttonStyle(.plain)
    }
}

struct StorageRiskPage:View {
    @ObservedObject var m:Model
    let close:() -> Void
    let add:() -> Void
    let inspect:() -> Void
    let recheck:(Source) -> Void
    @State private var chosen:StorageSafety.Risk?

    var body:some View {
        let report = m.storageSafety
        let options = report.risks
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:14) {
                Button(action:close) { Label("存储管理",systemImage:"chevron.left") }
                    .foregroundStyle(Color.accentInk).keyboardShortcut(.cancelAction)
                Divider().frame(height:19)
                Text("需要核对 · \(report.count) 项").font(KeptUI.title).monospacedDigit()
                Spacer()
                Button("存储检查",action:inspect).buttonStyle(ActionStyle())
            }
            if let current = chosen.flatMap({ options.contains($0) ? $0 : nil }) ?? options.first {
                if options.count > 1 {
                    ChoiceSegments("核对类型",selection:Binding(get:{ current },set:{ chosen = $0 }),
                                   options:options.map { Choice($0,"\($0.rawValue) \(report.groups[$0]?.count ?? 0)") })
                } else { Text(current.rawValue).font(.headline) }
                header(current)
                let items = report.groups[current] ?? []
                KeptScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(items) { asset in
                            if asset.id != items.first?.id { Divider() }
                            StorageRiskRow(m:m,asset:asset,risk:current,finding:report.findings[asset.id],inspect:inspect)
                        }
                    }.padding(.horizontal,16).background(Color.shelf,in:RoundedRectangle(cornerRadius:14))
                }.id(current)
            } else {
                Label("暂时没有需要核对的素材",systemImage:"checkmark.circle").foregroundStyle(Color.accentInk)
                Spacer()
            }
        }.padding(.top,26).padding(.bottom,16)
    }

    private func guidance(_ risk:StorageSafety.Risk) -> String {
        switch risk {
        case .missing: return "上次检查没有找到原件。先从拍摄设备或备份找回原片和配套文件，再导入。"
        case .backup: return "只在备份中核实到完整文件。要在本地使用，请先取回原片和配套文件，再导入在册。"
        case .local: return "仅在本机或移动硬盘核实到完整文件。保留原件，复制到独立位置后再核对备份。"
        case .review: return "先核对下方的原因。目录清单、同盘重复文件都不能证明有独立副本。"
        }
    }

    private func header(_ risk:StorageSafety.Risk) -> some View {
        let targets = m.cat.sources.filter { ($0.remote || $0.backupFolder == true) && !$0.isApplePhotos }
        return HStack(spacing:14) {
            Text(guidance(risk)).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:0)
            if risk == .backup || risk == .missing {
                Button("从文件夹导入") { m.importing = true }.buttonStyle(ActionStyle(primary:true))
            } else if risk == .local || !targets.isEmpty {
                if targets.isEmpty {
                    Button("接入已有备份",action:add).buttonStyle(ActionStyle(primary:true))
                } else {
                    ChoiceMenu(label:"核对备份",value:"核对备份",tint:.accentInk) {
                        ForEach(targets) { target in
                            Button(m.cat.backupLocationName(target)) { recheck(target) }
                        }
                        Divider()
                        Button("接入已有备份",action:add)
                    }.fixedSize().disabled(m.busy || m.importWorking).help("按上一次方式检查指定位置，可能会读取硬盘或网络文件")
                }
            }
        }.frame(minHeight:36)
    }
}

private struct StorageRiskRow:View {
    @ObservedObject var m:Model
    let asset:Asset
    let risk:StorageSafety.Risk
    let finding:String?
    let inspect:() -> Void

    private func offline(_ source:Source) -> Bool {
        if asset.sample { return !source.connected }
        if let state = m.cat.diskMatch(source,in:m.disks) { return state != .matched }
        return source.remote && !source.connected
    }

    private func note(_ verified:Location?,apple:Source?) -> String {
        if let finding { return finding }
        if risk == .missing { return "仅有历史记录，未找到原件" }
        if asset.conflict { return "文件版本有冲突，请核对各位置的内容" }
        if asset.copyProtection == .shared { return "多份文件在同一介质上，或无法确认位置独立" }
        if let verified {
            let source = verified.source
            let other = asset.inventoryHits.isEmpty ? "" : " · 另有清单匹配"
            return source.displayName+(offline(source) ? " · 上次核实，请接入设备" : "")+other
        }
        if let apple { return apple.name+" · 请在 Apple 照片中核对原件" }
        if let hit = asset.inventoryHits.values.first { return hit.name+" · 仅匹配文件名和大小" }
        if let missing = asset.locations.first?.copy.missingLivePart { return "实况照片缺少"+missing }
        return "请核对原片和配套文件是否保存在同一个位置"
    }

    var body:some View {
        let verified = asset.verifiedLocations.first
        let apple = asset.locations.first { $0.source.isApplePhotos }?.source
        let hint = note(verified,apple:apple)
        HStack(spacing:14) {
            MediaFrame(asset:asset,store:m.store,revision:m.previewRevision)
                .frame(width:54,height:46).clipShape(RoundedRectangle(cornerRadius:7))
            VStack(alignment:.leading,spacing:5) {
                Text(asset.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(asset.name)
                Text(hint).font(.callout).foregroundStyle(Color.muted).lineLimit(2).help(hint)
            }.frame(maxWidth:.infinity,alignment:.leading)
            Text(sizeText(asset.bytes)).font(.callout).monospacedDigit().foregroundStyle(Color.muted)
            if finding != nil {
                Button("核对原件",action:inspect).foregroundStyle(Color.accentInk)
            } else if let verified, !offline(verified.source), !verified.source.path.isEmpty || asset.sample {
                Button("在访达中显示") { m.revealOriginal(verified) }
                    .foregroundStyle(Color.accentInk).help(verified.source.path)
            } else if let apple {
                Button("同步图库") { m.showPhotoSync(only:apple.id) }.foregroundStyle(Color.accentInk)
                    .disabled(apple.mountedPhotos(m.disks) == nil)
            }
            Button("在图库查看") {
                m.showCollection(SmartCollection(section:"存储管理",title:risk.rawValue,reason:hint,items:[asset]),storage:true)
                m.selected = asset.id
            }.buttonStyle(ActionStyle())
        }.frame(minHeight:72).padding(.vertical,2)
    }
}
