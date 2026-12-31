import Foundation

func exerciseCleanupDemo() throws {
    var fresh = Catalog.example(year:2026)
    precondition(fresh.addDemoScenes(year:2026))
    try fresh.validate()
    let items = Dictionary(uniqueKeysWithValues:fresh.assets().map { ($0.id,$0) })
    let samples:Set<String> = ["308","309","310","312","315","317"]
    precondition(items.count == 109 && fresh.current.cleanupDemoSeeded == true)
    let video = items["501"]!
    precondition(video.kind == .video && video.bytes == 48_000_000 && video.bytes < items["1"]!.bytes)
    precondition(video.stem == items["1"]!.stem+"_转存" && video.day == items["1"]!.day)
    for id in samples.union(["300","301","304","305","501"]) {
        let item = items[id]!
        precondition(!item.onlyKnownCopy && !item.favorite && !item.conflict)
        precondition(item.locations.contains { $0.source.medium == .mac })
        precondition(item.locations.contains { $0.source.medium == .network })
    }
    precondition(items["318"]!.onlyKnownCopy && items["2"]!.favorite)
    precondition(fresh.projects.contains { $0.members.contains("0") })
    precondition(!fresh.addDemoScenes(year:2027))

    // An older, expanded demo may already have edits and permanent deletions.
    let nas = fresh.sources.firstIndex { $0.medium == .network }!
    var old = fresh
    old.libraries[old.activeIndex].cleanupDemoSeeded = nil
    for i in old.sources.indices { old.sources[i].copies.removeAll { $0.id == "501" } }
    old.sources[nas].copies.removeAll { samples.contains($0.id) }
    old.deleted["308"] = Date()
    old = try TrashPlan(["308"],in:old).result()
    old.deleted["309"] = Date()
    old.favorites.insert("310")
    old.projects[0].members.insert("312")
    old.libraries[old.activeIndex].ignoredCleanup = ["similar":["317"]]
    let projects = old.projects
    let favorites = old.favorites
    let deleted = old.deleted
    precondition(old.addDemoScenes(year:2027))
    try old.validate()
    precondition(old.projects == projects && old.favorites == favorites && old.deleted == deleted)
    precondition(old.assets().count == 108 && old.current.suppressedIDs.contains("308"))
    precondition(old.assets().contains { $0.id == "501" })
    precondition(!old.sources.contains { source in source.copies.contains { $0.id == "308" } })
    let backups = Set(old.sources[nas].copies.map(\.id)).intersection(samples)
    precondition(backups == samples.subtracting(["308","309","317"]))
    precondition(old.current.ignoredCleanup == ["similar":["317"]])

    // Deliberately removing a location must survive a save and reopen.
    old.sources[nas].copies.removeAll { $0.id == "315" }
    var reopened = try JSONDecoder().decode(Catalog.self,from:JSONEncoder().encode(old))
    precondition(!reopened.addDemoScenes(year:2028))
    precondition(!reopened.sources[nas].copies.contains { $0.id == "315" })
    reopened.deleted["501"] = Date()
    reopened = try TrashPlan(["501"],in:reopened).result()
    precondition(!reopened.addDemoScenes(year:2028) && !reopened.assets().contains { $0.id == "501" })

    var missing = Catalog.example(year:2026)
    missing.deleted["1"] = Date()
    missing = try TrashPlan(["1"],in:missing).result()
    precondition(missing.addDemoScenes(year:2026) && !missing.assets().contains { $0.id == "501" })
    print("PASS · cleanup demo, protected examples, one-time upgrade and deletion persistence")
}
