import SwiftUI

// Use the same target order as the tile badges, even if a drive receives
// nothing in the current selection. No volume queries while drawing the bar.
struct ImportDistribution:View {
    private let writes:[Destination]
    private let locationOnly:Bool
    private let simulated:Bool

    // Photo badges always sit on dark scrims, even in a light window.
    private static let palette:[(ink:Color,badge:Color)] = [
        (.accentInk,Color(red:0.38,green:0.88,blue:0.75)),
        (.diskBlue,Color(red:0.4,green:0.73,blue:1)),
        (.diskPurple,Color(red:0.75,green:0.63,blue:1)),
        (.diskPink,Color(red:1,green:0.52,blue:0.65)),
        (.diskGold,Color(red:1,green:0.81,blue:0.28))
    ]
    static func color(_ index:Int,onPhoto:Bool = false) -> Color {
        let pair = palette[index % palette.count]
        return onPhoto ? pair.badge : pair.ink
    }

    private struct Destination:Identifiable {
        let id:Int
        let name:String
        let icon:String
        let tint:Color
        let amount:String
        let bytes:Int64

        init(_ index:Int,_ target:Source?,macID:String,rows:[ImportRow]) {
            id = index
            name = target?.displayName ?? "未分配"
            icon = target == nil ? "exclamationmark.triangle" : (target?.id == macID ? MacModel.current.symbol : "externaldrive")
            tint = target == nil ? .warn : ImportDistribution.color(index)
            bytes = HotDistribution.bytes(rows)
            let restored = rows.lazy.filter { $0.kind == .restore }.count
            var parts = [String]()
            if rows.count > restored { parts.append("\(rows.count - restored) 项 · "+sizeText(bytes)) }
            if restored > 0 { parts.append("恢复 \(restored) 项") }
            amount = parts.joined(separator:" + ")
        }
    }

    init(proposal:HotProposal,balance:Bool) {
        let session = proposal.session
        let plan = proposal.plan(balance)
        let macID = session.settings.macID
        var assigned = [Destination]()
        for (index,target) in session.targets.enumerated() {
            guard let rows = plan.incoming[target.id], !rows.isEmpty else { continue }
            assigned.append(Destination(index,target.source,macID:macID,rows:rows))
        }
        if !plan.unplaced.isEmpty {
            assigned.append(Destination(-1,nil,macID:macID,rows:plan.unplaced))
        }
        writes = assigned
        locationOnly = proposal.bytes == 0
        simulated = false
    }

    init(simulating target:Source,rows:[ImportRow]) {
        writes = [Destination(0,target,macID:target.medium == .disk ? "" : target.id,rows:rows)]
        locationOnly = rows.allSatisfy { $0.kind == .restore }
        simulated = true
    }

    var body:some View {
        HStack(spacing:13) {
            if simulated { Text("模拟分配").fixedSize() }
            if let only = writes.first, writes.count == 1, only.id >= 0 {
                Image(systemName:only.icon).foregroundStyle(only.tint)
                Text((locationOnly ? "原件保留在 " : "存入 ")+only.name)
                    .lineLimit(1).truncationMode(.middle).help(only.name)
            } else {
                if writes.lazy.filter({ $0.bytes > 0 }).count > 1 { bar(writes) }
                legend(writes)
            }
            if simulated { Text("不会复制文件").fixedSize() }
        }.font(.callout).monospacedDigit().foregroundStyle(Color.muted)
    }

    private func bar(_ places:[Destination]) -> some View {
        let total = max(1,places.reduce(Int64(0)) { $0 + $1.bytes })
        return Canvas { context,size in
            var x:CGFloat = 0
            for place in places where place.bytes > 0 {
                let width = size.width * CGFloat(place.bytes) / CGFloat(total)
                let rect = CGRect(x:x,y:0,width:width,height:size.height)
                context.fill(Path(rect),with:.color(place.tint))
                x += width
            }
        }.frame(width:116,height:6).clipShape(Capsule()).accessibilityHidden(true)
            .help("按本次写入量分配，恢复和迁移的原件不计入。")
    }

    private func legend(_ places:[Destination]) -> some View {
        let labels = ForEach(places) { place in
            HStack(spacing:6) {
                Image(systemName:place.icon).foregroundStyle(place.tint)
                Text(place.name).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
                Text(place.amount).fixedSize()
            }.help(place.name+" · "+place.amount)
                .accessibilityElement(children:.ignore).accessibilityLabel(place.name+"，"+place.amount)
        }
        return ViewThatFits(in:.horizontal) {
            HStack(spacing:18) { labels }.fixedSize()
            LazyVGrid(columns:[GridItem(.adaptive(minimum:232),spacing:14,alignment:.leading)],spacing:6) { labels }
        }
    }
}

// A notice about this preview only. A single action skips the moves without
// changing the import selection, the default strategy or any disk contents.
struct ImportMigrationNotice:View {
    let proposal:HotProposal
    @Binding var balance:Bool

    var body:some View {
        HStack(spacing:14) {
            if balance {
                Text("将自动迁移").fontWeight(.medium).foregroundStyle(Color.warn).fixedSize()
                VStack(alignment:.leading,spacing:6) {
                    ForEach(proposal.session.targets.indices,id:\.self) { index in
                        let target = proposal.session.targets[index]
                        if let rows = proposal.smart.moves[target.id], !rows.isEmpty {
                            route(to:target,index:index,rows:rows)
                        }
                    }
                }
                Text("撤回导入不会移回").foregroundStyle(Color.muted).fixedSize()
            } else {
                Image(systemName:"info.circle").foregroundStyle(Color.muted).accessibilityHidden(true)
                Text("这次导入不移动旧原件。下次导入仍会自动判断。")
            }
            Spacer(minLength:4)
            Button(balance ? "仅本次不迁移" : "恢复自动迁移") { balance.toggle() }
                .buttonStyle(.plain).foregroundStyle(Color.accentInk).fixedSize()
                .help(balance ? "只用现有空间分配本批素材，下次导入会自动判断。" : "恢复这次导入的自动迁移方案。")
        }.font(.callout).foregroundStyle(Color.ink)
            .padding(.horizontal,12).padding(.vertical,9)
            .background(Color.surface,in:RoundedRectangle(cornerRadius:8,style:.continuous))
    }

    private func route(to target:HotTarget,index:Int,rows:[ImportRow]) -> some View {
        let source = proposal.session.mac?.source.displayName ?? MacModel.current.rawValue
        let amount = proposal.movedYears(rows)+"\(rows.count) 项旧原件 · "+sizeText(HotDistribution.bytes(rows))
        return HStack(spacing:7) {
            Image(systemName:"internaldrive").foregroundStyle(Color.accentInk)
            Text(source).lineLimit(1).truncationMode(.middle)
            Image(systemName:"arrow.right").foregroundStyle(Color.muted).padding(.horizontal,2)
            Image(systemName:"externaldrive").foregroundStyle(ImportDistribution.color(index))
            Text(target.source.name).lineLimit(1).truncationMode(.middle)
            Text(amount).monospacedDigit().foregroundStyle(Color.muted).fixedSize().padding(.leading,4)
        }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("从"+source+"迁移至"+target.source.name+"，"+amount)
        .help("从"+source+"迁移至"+target.source.name+"，校验目标副本后才移除原位置文件。")
    }
}
