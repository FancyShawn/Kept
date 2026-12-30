import Foundation

// Both alternatives are frozen from the same preview. Switching the strategy
// here never scans a disk, modifies a preference, or schedules any work.
struct HotProposal:Identifiable {
    let id = UUID()
    let session:HotSession
    let ids:Set<UUID>
    let smart:HotDistribution
    let direct:HotDistribution?
    let reviews:Int
    let bytes:Int64
    let actions:String
    init(session:HotSession,ids:Set<UUID>) {
        self.session = session
        self.ids = ids
        smart = session.distribute(ids,balance:true)
        direct = !session.optimizing && smart.moveCount > 0 ? session.distribute(ids,balance:false) : nil
        let selected = ImportSummary(rows:session.plan.rows,selected:ids)
        reviews = selected.manual
        bytes = selected.bytes
        actions = selected.actions
    }
    var needsReview:Bool { session.optimizing || smart.moveCount > 0 || !smart.unplaced.isEmpty }

    var destinations:String {
        session.targets.compactMap { target in
            guard let rows = smart.incoming[target.id], !rows.isEmpty else { return nil }
            return target.source.name+" "+sizeText(HotDistribution.bytes(rows))
        }.joined(separator:" · ")
    }

    func plan(_ balance:Bool) -> HotDistribution { balance ? smart : direct ?? smart }
}
