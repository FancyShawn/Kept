import SwiftUI
import Charts

struct UsagePanel:View {
    @ObservedObject var m:Model
    @State private var days = 30
    @State private var clearing = false
    @State private var automatic = false
    @State private var failure = ""
    private typealias Row = UsageLog.Entry
    private func selected(_ rows:[Row]) -> [Row] { rows.filter { ($0.origin == .automatic) == automatic } }
    private func count(_ rows:[Row]) -> Int { rows.reduce(0) { $0 + $1.count } }

    var body:some View {
        let rows = selected(m.usage.period(days))
        let groups = Dictionary(grouping:rows,by:\.feature)
        let previous = days == 0 ? [] : selected(m.usage.period(days,offset:days))
        let ranked = groups.keys.sorted {
            let a = count(groups[$0]!), b = count(groups[$1]!)
            return a == b ? $0.rawValue < $1.rawValue : a > b
        }
        VStack(alignment:.leading,spacing:20) {
            HStack {
                Text("使用分析").font(KeptUI.title)
                Spacer()
                Button("导出 CSV…") { export(rows) }.buttonStyle(ActionStyle()).disabled(rows.isEmpty)
                Button("清空记录…") { clearing = true }.buttonStyle(ActionStyle()).disabled(m.usage.rows.isEmpty)
            }
            HStack {
                Toggle("记录本库使用情况",isOn:Binding(get:{ m.usage.enabled },set:m.setUsage)).toggleStyle(.switch)
                Spacer()
                Text("仅保存在本机，不记录搜索词、文件名或路径。").font(KeptUI.caption).foregroundStyle(Color.muted)
            }
            if !m.usageError.isEmpty { Text(m.usageError).foregroundStyle(Color.warn) }
            if !failure.isEmpty { Text(failure).foregroundStyle(Color.warn) }
            HStack {
                ChoiceSegments("统计范围",selection:$days,options:[Choice(7,"7 天"),Choice(30,"30 天"),Choice(90,"90 天"),Choice(0,"全部")])
                    .frame(width:280)
                Spacer()
                ChoiceSegments("操作来源",selection:$automatic,options:[Choice(false,"主动操作"),Choice(true,"自动任务")]).frame(width:190)
            }
            let features = UsageFeature.allCases.filter { ($0 == .audit || $0 == .scheduled) == automatic }
            let totals = Dictionary(grouping:rows,by:\.day).mapValues(count)
            VStack(alignment:.leading,spacing:14) {
                HStack {
                    metric("活跃天数","\(totals.count) 天")
                    metric("操作次数","\(count(rows)) 次")
                    metric("使用功能","\(ranked.count) / \(features.count)")
                    if days > 0 {
                        let delta = count(rows) - count(previous)
                        metric("较前 \(days) 天",(delta > 0 ? "+" : "")+"\(delta) 次")
                    }
                }
                if rows.isEmpty {
                    Text("所选时段暂无记录").foregroundStyle(Color.muted).frame(maxWidth:.infinity,minHeight:80)
                } else {
                    Chart(totals.keys.sorted(),id:\.self) { day in
                        BarMark(x:.value("日期",day,unit:.day),y:.value("次数",totals[day] ?? 0))
                            .foregroundStyle(Color.accentInk)
                    }.chartXScale(domain:chartStart(totals)...Calendar.current.startOfDay(for:Date()).addingTimeInterval(86400))
                    .frame(height:110)
                }
            }.padding(16).background(Color.shelf,in:RoundedRectangle(cornerRadius:KeptUI.panelRadius))
            if !rows.isEmpty {
                Text("功能排行").font(KeptUI.section)
                VStack(spacing:10) {
                    line(["功能","入口","次数","天数","最近使用","处理项数"])
                    ForEach(ranked,id:\.self) { feature in
                        let entries = groups[feature] ?? []
                        Divider()
                        line([feature.rawValue,Set(entries.map { $0.origin.rawValue }).sorted().joined(separator:"、"),
                              String(count(entries)),String(Set(entries.map(\.day)).count),
                              entries.map(\.day).max()?.formatted(date:.numeric,time:.omitted) ?? "—",
                              String(entries.reduce(0) { $0 + $1.items })])
                    }
                }.monospacedDigit()
                ForEach([UsageFeature.transfer,.export],id:\.self) { feature in
                    if let entries = groups[feature] {
                        let percent = count(entries.filter { $0.result == .done }) * 100 / count(entries)
                        let cancelled = count(entries.filter { $0.result == .cancelled })
                        let failed = count(entries.filter { $0.result == .failed })
                        Text("\(feature.rawValue)   完成率 \(percent)%   ·   取消 \(cancelled) 次   ·   未完成 \(failed) 次")
                    }
                }
            }
            let history = selected(m.usage.rows)
            let recent = Set(selected(m.usage.period(30)).map(\.feature))
            let ever = Set(history.map(\.feature))
            Text("低频功能").font(KeptUI.section)
            Text("近 30 天未用过   "+names(features.filter { ever.contains($0) && !recent.contains($0) }))
            Text("从未记录   "+names(features.filter { !ever.contains($0) })).foregroundStyle(Color.muted)
        }
        .alert("清空当前库全部时段的使用记录？",isPresented:$clearing) {
            Button("取消",role:.cancel) {}
            Button("清空记录",role:.destructive) { m.clearUsage() }
        } message:{ Text("包括自动任务。此操作无法撤销，不影响素材和其他库。") }
    }
    private func chartStart(_ totals:[Date:Int]) -> Date {
        let today = Calendar.current.startOfDay(for:Date())
        let start = Calendar.current.date(byAdding:.day,value:1-(days == 0 ? 7 : days),to:today)!
        return days == 0 ? min(start,totals.keys.min() ?? start) : start
    }
    private func names(_ features:[UsageFeature]) -> String { features.isEmpty ? "无" : features.map(\.rawValue).joined(separator:"、") }
    private func metric(_ label:String,_ value:String) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(label).font(KeptUI.caption).foregroundStyle(Color.muted)
            Text(value).font(KeptUI.section).monospacedDigit()
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private func line(_ values:[String]) -> some View {
        HStack {
            ForEach(values.indices,id:\.self) { i in
                Text(values[i]).frame(maxWidth:.infinity,alignment:i < 2 ? .leading : .trailing)
            }
        }
    }
    private func export(_ rows:[Row]) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "在册使用分析.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try UsageLog.csv(rows).write(to:url,atomically:true,encoding:.utf8); failure = "" }
        catch { failure = error.localizedDescription }
    }
}
