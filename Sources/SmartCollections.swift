import Foundation

enum SmartPage:String,CaseIterable {
    case discover = "发现", cleanup = "智能清理"
}

struct SmartCollection:Identifiable {
    var id:String { section+"|"+title+"|"+(items.first?.id ?? "") }
    let section:String
    let title:String
    let reason:String
    let items:[Asset]
    var point:CapturePoint?
    var cleanupTopic:CleanupTopic?
    var suggestions = Set<String>()
    var ids:Set<String> { Set(items.map(\.id)) }
    var bytes:Int64 { items.reduce(0) { $0+$1.bytes } }
}

struct SmartScope {
    let title:String
    let reason:String
    let ids:Set<String>
    let storage:Bool
    let bySize:Bool
    let id = UUID()
}

// Location roles describe where to store files. Protection describes the
// evidence for this particular item, including items outside the daily range.
enum CopyProtection:String {
    case unverified = "完整性待核对"
    case single = "仅存一份"
    case oneVerified = "仅核实一份"
    case shared = "未确认独立备份"
    case independent = "已有独立备份"
}

extension Asset {
    var onlyKnownCopy:Bool { copyProtection != .independent }

    var verifiedLocations:[Location] {
        guard !conflict else { return [] }
        return locations.filter { location in
            !releasedIDs.contains(location.source.id) && location.source.verifiedIndex &&
            location.source.activeManual(year) == nil && location.copy.missingLivePart == nil &&
            files.allSatisfy { file in location.copy.files.contains { $0.hash == file.hash } }
        }
    }

    var copyProtection:CopyProtection { protection(of:verifiedLocations) }

    func protection(of complete:[Location]) -> CopyProtection {
        guard !complete.isEmpty else { return .unverified }
        if complete.count == 1 {
            let pending = !inventoryHits.isEmpty || !unchecked.isEmpty || locations.contains {
                !releasedIDs.contains($0.source.id) && ($0.source.isApplePhotos || $0.source.activeManual(year) != nil)
            }
            return pending ? .oneVerified : .single
        }
        for (i,location) in complete.enumerated() {
            let source = location.source
            if complete.prefix(i).contains(where:{ other in
                let peer = other.source
                guard source.id != peer.id, !source.sharesBackupStorage(with:peer) else { return false }
                // Two destinations sharing one backup plan provide one copy.
                if (source.remote || source.backupFolder == true) && (peer.remote || peer.backupFolder == true) && source.groupID == peer.groupID { return false }
                if source.medium == .mac && peer.medium == .mac { return false }
                let aVolume = source.diskUUID ?? location.device?.volumeID
                let bVolume = peer.diskUUID ?? other.device?.volumeID
                if let a = aVolume, let b = bVolume, a.lowercased() == b.lowercased() { return false }
                if let a = location.device?.id, a == other.device?.id { return false }
                // Two folders on the start-up disk don't become independent
                // because one was labelled NAS or cloud in the backup editor.
                if !sample && source.path.hasPrefix("/") && peer.path.hasPrefix("/") &&
                    MountedDisk.root(of:source.path) == nil && MountedDisk.root(of:peer.path) == nil { return false }
                if let a = source.deviceID, let b = peer.deviceID { return a != b }
                if let a = aVolume, let b = bVolume, !a.isEmpty && !b.isEmpty { return true }
                let physical:Set<Medium> = [.mac,.disk,.cloud,.network]
                guard let a = source.medium, let b = peer.medium else { return false }
                return a != b && physical.contains(a) && physical.contains(b)
            }) { return .independent }
        }
        return .shared
    }

    var chatImage:Bool {
        guard kind == .photo else { return false }
        let n = stem.lowercased()
        if ["mmexport","wx_camera_","wxwork","wechatimg","微信图片","qq图片","qqimage"].contains(where:n.hasPrefix) { return true }
        return locations.contains { location in
            location.copy.primary.lowercased().split(separator:"/").contains { ["wechat","微信","微信图片","qq_images","whatsapp images"].contains($0) }
        }
    }
}

struct SmartCollections {
    var rows = [SmartCollection]()
    static func calendarDay(_ day:String) -> Date? {
        let parts = day.split(separator:"-").compactMap { Int($0) }
        guard day.count == 10, parts.count == 3, (1...9999).contains(parts[0]), (1...12).contains(parts[1]),
              (1...31).contains(parts[2]) else { return nil }
        return Calendar(identifier:.gregorian).date(from:DateComponents(year:parts[0],month:parts[1],day:parts[2]))
    }

    init(items:[Asset],photos:PhotoIndex,index:InsightIndex,page:SmartPage,now:Date = Date(),
         category:(Asset)->ImageCategory) {
        let active = items.filter { $0.deleted == nil }
        let byID = Dictionary(uniqueKeysWithValues:active.map { ($0.id,$0) })
        let cal = Calendar(identifier:.gregorian)
        let today = cal.dateComponents([.year,.month,.day],from:now)
        func add(_ section:String,_ name:String,_ reason:String,_ list:[Asset],point:CapturePoint? = nil) {
            if !list.isEmpty { rows.append(SmartCollection(section:section,title:name,reason:reason,items:list,point:point)) }
        }
        func groups(_ sets:[[String]],_ section:String,_ title:String,_ detail:String) {
            for (n,ids) in sets.enumerated() {
                let list = ids.compactMap { byID[$0] }
                if list.count > 1 { add(section,title+" \(n+1)",detail,list) }
            }
        }
        let media = active.filter { $0.kind != .video && category($0) == .ordinary }
        if page == .cleanup {
            // Keep eligibility independent of the wording shown in a filter.
            func cleanup(_ topic:CleanupTopic,_ title:String,_ reason:String,_ items:[Asset],suggestions:Set<String> = []) {
                guard !items.isEmpty else { return }
                rows.append(SmartCollection(section:topic.title,title:title,reason:reason,items:items,
                                            cleanupTopic:topic,suggestions:suggestions))
            }
            func compare(_ sets:[[String]],_ topic:CleanupTopic,_ title:String,_ reason:String) {
                for ids in sets {
                    let items = ids.compactMap { byID[$0] }
                    if items.count > 1 { cleanup(topic,title,reason,items) }
                }
            }
            let images = active.filter { $0.kind == .photo }
            let flags = ["验证码","取件取餐","支付记录","订单物流","商品页面","二维码"]
            let cutoff = cal.date(byAdding:.day,value:-90,to:now) ?? now
            let temporary = images.filter { item in
                guard !item.favorite, item.projects.isEmpty, category(item) == .screenshot,
                      let date = Self.calendarDay(item.day), date < cutoff,
                      let info = index.entries[item.id] else { return false }
                return !Set(flags).isDisjoint(with:info.flags) && !info.flags.contains("疑似重要文档")
            }
            cleanup(.temporary,"超过 90 天的临时截图","按日期和文字推测，排除收藏、相册及识别出的重要文档",temporary,
                    suggestions:Set(temporary.filter { (index.entries[$0.id]?.flags ?? []) == ["验证码"] }.map(\.id)))
            for flag in flags {
                cleanup(.temporary,flag,"根据预览或原片识别，请核对用途和有效期",images.filter { index.entries[$0.id]?.flags.contains(flag) == true })
            }
            cleanup(.temporary,"聊天图片","文件名或目录含聊天应用标记",images.filter(\.chatImage))
            var dark = [Asset](), blur = [Asset](), flat = [Asset](), exposure = [Asset]()
            let quality = media.filter { item in
                guard !item.favorite, item.projects.isEmpty,
                      index.entries[item.id]?.flags.contains("疑似重要文档") != true else { return false }
                return !["星空","夜景","月亮","日出日落"].contains { tag in photos.photos[item.id]?.tags.contains(tag) == true }
            }
            for item in quality {
                guard let info = photos.photos[item.id], let low = info.tones.min(), let high = info.tones.max() else { continue }
                if high <= 22 || low >= 233 { dark.append(item) }
                else if Int(high)-Int(low) <= 19 { flat.append(item) }
                else if info.clipping >= 43 { exposure.append(item) }
                else if info.sharpness <= 4 { blur.append(item) }
            }
            cleanup(.quality,"接近全黑或全白","预览亮度几乎全部集中在极暗或极亮区域",dark,suggestions:Set(dark.map(\.id)))
            cleanup(.quality,"疑似误拍或遮挡","整体亮度变化很小，也可能是纯色构图",flat)
            cleanup(.quality,"曝光异常","预览中至少 43% 的像素接近黑色或白色",exposure)
            cleanup(.quality,"疑似模糊","边缘细节很少，请放大原片确认",blur)
            cleanup(.quality,"疑似闭眼","按眼部轮廓估算，侧脸和眯眼可能误判",quality.filter { index.entries[$0.id]?.closedEyes == true })
            let similar = Dictionary(uniqueKeysWithValues:photos.groups.enumerated().flatMap { n,group in group.map { ($0,n) } })
            let edited = index.versions.filter { ids in
                let known = ids.compactMap { similar[$0] }
                return known.count != ids.count || Set(known).count != 1
            }
            compare(edited,.similar,"疑似编辑版本","画面特征接近，可能有裁剪、滤镜或水印差异")
            compare(index.movies,.video,"疑似重复视频","时长接近且至少四个采样画面相似，未比较音轨")
            let large = active.filter { $0.bytes >= 100_000_000 }.sorted { $0.bytes > $1.bytes }
            cleanup(.space,"大文件","单项至少 100 MB，按体积从大到小排列",large)
            cleanup(.space,"长视频","视频时长超过 5 分钟",active.filter { (index.entries[$0.id]?.duration ?? 0) >= 300 })
            cleanup(.space,"屏幕录制","按录屏文件名识别",active.filter {
                let name = $0.stem.lowercased()
                return $0.kind == .video && ["录屏","屏幕录制","screenrecord","screen recording","rpreplay"].contains(where:name.contains)
            })
            cleanup(.space,"实况照片","包含静态照片和动态视频，删除将同时影响配套文件",active.filter { $0.kind == .live }.sorted { $0.bytes > $1.bytes })
            let pairs = Dictionary(grouping:media,by:{ $0.day+"|"+$0.stem.lowercased() })
            let raw = pairs.values.filter { assets in
                let types = Set(assets.flatMap { $0.files.map(\.ext) })
                return !types.isDisjoint(with:["DNG","ARW","NEF","CR2","CR3","RAF","RW2","ORF"]) && !types.isDisjoint(with:["JPG","JPEG","HEIC","HEIF"])
            }.flatMap { $0 }.sorted { $0.name < $1.name }
            cleanup(.space,"RAW 与成片","同一天且同名的不同格式，原始数据和成片用途不同",raw)
            return
        }
        let dated = media.filter { !$0.dateDisputed && $0.year > 0 && $0.day.count == 10 }
        let suffix = String(format:"-%02d-%02d",today.month!,today.day!)
        add("回忆","往年今日","历年同月同日拍摄",dated.filter { $0.day.hasSuffix(suffix) && $0.year < today.year! })
        let secondaries = Set(photos.groups.flatMap { $0.dropFirst() })
        let eligible = dated.filter { !secondaries.contains($0.id) || $0.favorite }
        let years = Dictionary(grouping:eligible,by:\.year)
        for year in years.keys.sorted(by:>) {
            let months = Dictionary(grouping:years[year]!,by:{ String($0.day.prefix(7)) })
            let chosen = months.keys.sorted().compactMap { month in
                months[month]!.max { a,b in
                    if a.favorite != b.favorite { return b.favorite }
                    return (photos.photos[a.id]?.score ?? -1000) < (photos.photos[b.id]?.score ?? -1000)
                }
            }
            add("回忆","\(year) 年精选","每月优先选一张收藏或画面清晰的照片",chosen)
        }
        let pets = Set(["猫","狗","宠物"])
        add("人物与宠物","宠物","按本机识别标签汇集",media.filter { !pets.isDisjoint(with:photos.photos[$0.id]?.tags ?? []) })
        add("人物与宠物","合影","画面中检测到多张脸",media.filter { (index.entries[$0.id]?.faces ?? 0) > 1 })
        groups(index.people,"人物与宠物","相似面孔","按脸部画面粗略分组，可能包含不同的人")
        let located = dated.filter { index.entries[$0.id]?.point != nil }
        let regions = Dictionary(grouping:located) { item in
            let p = index.entries[item.id]!.point!
            return "\(Int(floor(p.lat*20)))/\(Int(floor(p.lon*20)))"
        }
        for (_,list) in regions.sorted(by:{ $0.key < $1.key }) {
            let point = index.entries[list[0].id]!.point!
            add("拍摄地点",point.label,"同一经纬度网格内的照片",list,point:point)
        }
        let cameras = Dictionary(grouping:media,by:{ index.entries[$0.id]?.camera ?? "" })
        for name in cameras.keys.sorted() where !name.isEmpty {
            add("拍摄设备",name,"按原片中的拍摄设备型号分组",cameras[name]!)
        }
        let videos = active.filter { $0.kind == .video && !$0.dateDisputed && $0.year > 0 && $0.day.count == 10 }
        let days = Dictionary(grouping:dated+videos,by:\.day)
        var travel = [Asset](), previous:Date?
        func trip() {
            defer { travel.removeAll(keepingCapacity:true) }
            guard let start = travel.first, let end = travel.last, start.day != end.day,
                  let origin = index.entries[start.id]?.point,
                  travel.contains(where:{ (index.entries[$0.id]?.point?.km(to:origin) ?? 0) > 40 }) else { return }
            add("旅行线索",start.day+" 至 "+end.day,"连续拍摄日内，拍摄点相距超过 40 公里",travel)
        }
        func captureHour(_ a:Asset) -> Int? {
            a.captureClock.flatMap { Int($0.prefix(2)) } ?? index.entries[a.id]?.hour
        }
        for day in days.keys.sorted() {
            guard let date = Self.calendarDay(day) else { continue }
            let list = days[day]!.sorted { (captureHour($0) ?? -1,$0.id) < (captureHour($1) ?? -1,$1.id) }
            let gps = list.filter { index.entries[$0.id]?.point != nil }
            if let previous, cal.dateComponents([.day],from:previous,to:date).day != 1 { trip() }
            if !gps.isEmpty { travel += gps; previous = date }
            var events = [[Asset]]()
            for item in list {
                if let last = events.last?.last {
                    let a = index.entries[last.id], b = index.entries[item.id]
                    let hours = (captureHour(item) ?? 0)-(captureHour(last) ?? captureHour(item) ?? 0)
                    let km = a?.point.flatMap { old in b?.point.map { old.km(to:$0) } } ?? 0
                    if hours <= 4 && km <= 25 { events[events.count-1].append(item); continue }
                }
                events.append([item])
            }
            for event in events where event.count >= 3 {
                let tags = event.flatMap { photos.photos[$0.id]?.tags ?? [] }
                let top = Dictionary(grouping:tags,by:{ $0 }).map { ($0.key,$0.value.count) }.sorted { ($0.1,$0.0) > ($1.1,$1.0) }.first
                let tag = (top?.1 ?? 0) >= 2 ? " · "+top!.0 : ""
                add("拍摄事件",day+tag,"按同日拍摄、可用时间与位置归组，可建为相册",event)
            }
        }
        trip()
    }
}

extension Model {
    func recentEvent(_ operation:UUID) -> SmartCollection? {
        let ids = Set(cat.sources.flatMap { ($0.batches ?? []).filter {
            $0.operation == operation && !$0.withdrawn
        }.flatMap { $0.files.map(\.hash) } })
        guard ids.count >= 3 else { return nil }
        let batch = all.filter { ids.contains($0.id) && $0.deleted == nil }
        let rows = SmartCollections(items:batch,photos:photoIndex,index:insights,page:.discover,category:category).rows
        return rows.filter { $0.section == "拍摄事件" || $0.section == "旅行线索" }.max { $0.items.count < $1.items.count }
    }

    // Only suggest a year bracketed by two close sequence numbers in the
    // same source directory, never rewrite embedded metadata.
    func nearbyYear(_ asset:Asset) -> Int? {
        guard asset.year == 0 || asset.dateDisputed, let location = asset.locations.first else { return nil }
        func number(_ file:String) -> (String,Int)? {
            let stem = (file as NSString).deletingPathExtension
            let suffix = stem.reversed().prefix(while:\.isNumber)
            guard (2...6).contains(suffix.count), let n = Int(String(suffix.reversed())) else { return nil }
            return (String(stem.dropLast(suffix.count)),n)
        }
        func sequence(_ location:Location) -> String {
            let copy = location.copy
            guard let folder = copy.captureFolder else { return location.source.id+"/"+copy.primary }
            return folder+"/"+copy.files[0].name
        }
        guard let (prefix,n) = number(sequence(location)) else { return nil }
        var lower:(Int,Int)?, upper:(Int,Int)?
        for candidate in all where candidate.deleted == nil && candidate.year > 0 && !candidate.dateDisputed {
            let matching = candidate.locations.first { other in
                if let name = location.copy.captureFolder { return other.copy.captureFolder == name }
                return other.source.id == location.source.id
            }
            guard let copy = matching,
                  let (p,k) = number(sequence(copy)), p == prefix, abs(k-n) <= 20 else { continue }
            if k < n && k > (lower?.0 ?? -1) { lower = (k,candidate.year) }
            if k > n && k < (upper?.0 ?? Int.max) { upper = (k,candidate.year) }
        }
        guard let year = lower?.1, year == upper?.1 else { return nil }
        return year
    }

    func showCollection(_ row:SmartCollection,storage:Bool = false) {
        go(.all)
        smartScope = SmartScope(title:row.title,reason:row.reason,ids:row.ids,storage:storage,bySize:row.section == "空间占用")
    }

    func clearInsights() {
        insightJob?.cancel()
        insightJob = nil
        insightToken = UUID()
        insightProgress.done = nil
        insights = InsightIndex()
    }

    func startInsights() {
        guard cat.isMainLibrary, !busy, !importWorking, insightJob == nil else { return }
        let input = all.filter { $0.deleted == nil }
        let context = cat, token = UUID()
        guard !input.isEmpty,
              let path = demo ? Bundle.main.resourceURL?.appendingPathComponent("Samples") : store.cache else { return }
        insightToken = token
        insightProgress.done = 0
        insightJob = Task.detached(priority:.utility) { [weak self] in
            guard let self else { return }
            let fresh = try? await MediaReader.read(input,catalog:context,previews:path) { count in
                await MainActor.run {
                    if self.insightToken == token { self.insightProgress.done = count }
                }
            }
            await MainActor.run {
                guard self.insightToken == token else { return }
                self.insightProgress.done = nil
                self.insightJob = nil
                guard !Task.isCancelled, var fresh else { self.note("已停止分析"); return }
                fresh.restrict(Set(self.all.filter { $0.deleted == nil }.map(\.id)))
                self.insights = fresh
                self.note("已分析 \(fresh.entries.count) 项，结果仅在本次图库会话中使用")
            }
        }
    }
}
