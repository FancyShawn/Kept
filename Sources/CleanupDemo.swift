import Foundation

extension InsightIndex {
    // The bundled videos have posters only. Supply the known fixture pair
    // at the input to the normal comparison and keeper-selection pipeline.
    func includingSampleMovies(_ assets:[String:Asset]) -> Self {
        guard assets["1"]?.kind == .video, assets["501"]?.kind == .video,
              !movies.contains(where:{ $0.contains("501") }) else { return self }
        var seeded = self
        seeded.movies.append(["1","501"])
        return seeded
    }
}

extension Catalog {
    // Seed the shipped catalog once, so removing a NAS copy later remains
    // effective across launches. No physical originals are created.
    mutating func addCleanupDemoCopies(mac:Int,nas:Int?,reduced:[Int]) -> Bool {
        guard demo, isMainLibrary, current.cleanupDemoSeeded != true, sources[mac].path.isEmpty else { return false }
        libraries[activeIndex].cleanupDemoSeeded = true
        let excluded = current.suppressedIDs.union(current.ignoredCleanup?.values.flatMap { $0 } ?? [])
        let recorded = sources.flatMap { $0.copies + ($0.previousCopies ?? []) }
        var export:CopyInfo?
        if !excluded.contains("1"), !excluded.contains("501"),
           deleted["1"] == nil, deleted["501"] == nil, current.pendingCleanup?["501"] == nil,
           !recorded.contains(where:{ $0.id == "501" }),
           let original = sources[mac].copies.first(where:{ $0.id == "1" && $0.files[0].ext == "MOV" }) {
            let path = original.files[0].stem+"_转存.MOV"
            if !recorded.contains(where:{ $0.primary == path }) {
                let file = Component(ext:"MOV",size:48_000_000,hash:"501",file:path)
                let copy = CopyInfo(day:original.day,place:original.place,files:[file])
                sources[mac].copies.append(copy)
                export = copy
            }
        }
        guard let nas, sources[nas].path.isEmpty, sources[nas].groupID == .nas,
              sources[nas].verifiedIndex else { return true }
        let remote = sources[nas].copies
        if let export { sources[nas].copies.append(export) }
        let indexed = remote + (sources[nas].previousCopies ?? [])
        let samples:Set<String> = ["308","309","310","312","315","317"]
        for copy in sources[mac].copies where samples.contains(copy.id) {
            guard let id = Int(copy.id), reduced.indices.contains(id-308),
                  deleted[copy.id] == nil, !excluded.contains(copy.id),
                  current.pendingCleanup?[copy.id] == nil, releasedMedia[copy.id] == nil,
                  !indexed.contains(where:{ $0.id == copy.id || $0.primary == copy.primary }),
                  let original = remote.first(where:{ $0.id == String(reduced[id-308]) }),
                  copy.files.count == 1, copy.primary == original.files[0].stem+"_转存.jpg" else { continue }
            sources[nas].copies.append(copy)
        }
        return true
    }
}
