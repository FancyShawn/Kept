import Foundation

func exerciseHotAllocator() {
    typealias Volume = HotAllocator.Volume
    typealias Item = HotAllocator.Item
    let mac = Volume(id:"Mac",total:100,free:5,reserve:5)
    let disk = Volume(id:"HD1",total:100,free:70,reserve:5)
    let cutoff = "2026-06-01"
    func item(_ bytes:Int64,_ day:String = "2026-09-15",_ allowed:[String] = ["Mac","HD1"]) -> Item {
        Item(id:UUID(),day:day,bytes:bytes,allowed:allowed)
    }
    func plan(_ volumes:[Volume],_ incoming:[Item],_ old:[Item],_ balance:Bool = true) -> HotAllocator.Plan {
        let p = HotAllocator.allocate(macID:"Mac",volumes:volumes,incoming:incoming,
                                      residents:old,recentSince:cutoff,balance:balance)
        precondition(Set(incoming.map(\.id)) == Set(p.incoming.keys).union(p.unplaced))
        precondition(Set(p.incoming.keys).isDisjoint(with:p.unplaced))
        precondition(balance || p.moves.isEmpty)
        for volume in volumes {
            var available = volume.free - volume.reserve
            if volume.id == "Mac" {
                for moving in old where p.moves[moving.id] != nil { available += moving.bytes }
            }
            for moving in old where p.moves[moving.id] == volume.id {
                precondition(moving.allowed.contains(volume.id) && volume.id != "Mac")
                available -= moving.bytes
                precondition(available >= 0)
            }
            for row in incoming where p.incoming[row.id] == volume.id {
                precondition(row.allowed.contains(volume.id))
                available -= row.bytes
                precondition(available >= 0)
            }
        }
        return p
    }
    let old = (0..<5).map { item(10,"2022-0"+String($0+1)+"-01",["HD1"]) }
    let fresh = item(20)
    let balanced = plan([mac,disk],[fresh],old.reversed())
    precondition(balanced.moves == [old[0].id:"HD1",old[1].id:"HD1"])
    precondition(balanced.incoming == [fresh.id:"Mac"])
    let onlyNew = plan([mac,disk],[fresh],old,false)
    precondition(onlyNew.incoming == [fresh.id:"HD1"] && onlyNew.moves.isEmpty)
    precondition(plan([mac,disk],[fresh],old) == balanced)
    let small = item(3)
    let low = Volume(id:"Mac",total:100,free:1,reserve:15)
    let debt = plan([low,disk],[small],old)
    precondition(debt.moves.count == 2 && debt.incoming[small.id] == "Mac")
    let insufficient = plan([low,disk],[small],[old[0]])
    precondition(insufficient.moves.isEmpty && insufficient.incoming[small.id] == "HD1")
    print("PASS · balance moves only the oldest groups needed, opt-out never moves files, reserves survive migration")

    let large = Volume(id:"HD2",total:100,free:100,reserve:0)
    let half = Volume(id:"HD1",total:50,free:50,reserve:0)
    let batch = (0..<120).map { _ in item(1,"2021",["Mac","HD1","HD2"]) }
    let split = plan([mac,half,large],batch,old)
    precondition(split.moves.isEmpty && split.unplaced.isEmpty)
    precondition(split.incoming.values.filter { $0 == "HD1" }.count == 40)
    precondition(split.incoming.values.filter { $0 == "HD2" }.count == 80)
    let headroom = Volume(id:"Mac",total:100,free:25,reserve:5)
    let earlier = item(20,cutoff)
    let mixed = plan([headroom,disk],[earlier,fresh],[],false)
    precondition(mixed.incoming == [fresh.id:"Mac",earlier.id:"HD1"])
    let fill = item(60,"2024",["HD1"])
    let fixed = plan([headroom,disk],[item(20,"2023"),fill],[])
    precondition(fixed.incoming[fill.id] == "HD1" && fixed.incoming.values.contains("Mac"))
    let macAnchor = item(20,"2024",["Mac"])
    let anchored = plan([headroom,disk],[fresh,macAnchor],[],false)
    precondition(anchored.incoming == [fresh.id:"HD1",macAnchor.id:"Mac"])
    let offline = plan([mac],[fresh],old)
    precondition(offline.moves.isEmpty && offline.unplaced == [fresh.id])
    precondition(plan([disk],[fresh],old).incoming[fresh.id] == "HD1")
    precondition(plan([],[fresh],old).unplaced == [fresh.id])
    print("PASS · proportional disk use, newest first, pinned sidecars, independent online volumes")

    let huge = item(80)
    let noSplit = plan([mac,disk],[huge],old)
    precondition(noSplit.moves.isEmpty && noSplit.unplaced == [huge.id])
    let notOld = ["","0000","未知时间","2026",cutoff,"2026-06-02"].map { item(20,$0,["HD1"]) }
    let rejected = plan([mac,disk],[fresh],notOld+[old[0],old[0]])
    precondition(rejected.moves.isEmpty && rejected.incoming[fresh.id] == "HD1")
    let expansion = [6,4,4,3,3].map { item(Int64($0),"2022",["A","B"]) }
    let pair = ["A","B"].map { Volume(id:$0,total:10,free:10,reserve:0) }
    precondition(plan(pair,expansion,[]).unplaced.isEmpty)
    let limited = [Volume(id:"Mac",total:10,free:2,reserve:0),
                   Volume(id:"A",total:10,free:6,reserve:0),pair[1]]
    let retry = plan(limited,[item(4,"2026",["Mac","A","B"]),item(6,"2021",["Mac","A"])],
                     [item(4,"2020",["A"])])
    precondition(retry.unplaced.isEmpty && retry.moves.isEmpty)
    func optimize(_ volumes:[Volume],_ residents:[Item]) -> HotAllocator.Plan {
        HotAllocator.optimize(macID:"Mac",volumes:volumes,residents:residents,recentSince:cutoff)
    }
    let optimized = optimize([low,disk],old.reversed())
    precondition(optimized.moves == balanced.moves && optimized.incoming.isEmpty && optimized.unplaced.isEmpty)
    precondition(optimize([mac,disk],old).moves.isEmpty)
    precondition(optimize([low],old).moves.isEmpty)
    precondition(optimize([low,disk],notOld).moves.isEmpty)
    precondition(optimize([low,disk],[old[0]]).moves == [old[0].id:"HD1"])
    print("PASS · atomic oversized items, unknown dates, duplicate resident IDs, fragmentation and manual reserve optimization")
}
