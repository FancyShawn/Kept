import Foundation

func exerciseImportSummary() {
    let library = Catalog.example(year:2026)
    let plan = ImportPlan.sample(library,year:2026)!
    let rows = plan.rows
    let recommended = Set(rows.filter(\.recommended).map(\.id))
    let preview = ImportSummary(rows:rows,selected:recommended)
    precondition(rows.count == 9 && preview.fresh == 2 && preview.fills == 2)
    precondition(rows.filter { $0.kind == .duplicate }.count == 4)
    precondition(rows.filter { $0.kind == .review && !$0.allowed }.count == 1)
    precondition(preview.manual == 0 && preview.replicas == 0 && preview.untouched == 5)
    precondition(preview.chosen.count == 4 && preview.files == 4 && !preview.actions.isEmpty)
    let fills = preview.chosen.filter { $0.kind == .fill }
    precondition(fills.allSatisfy { row in
        row.anchor != nil && row.writes.map(\.part.ext) == ["XMP"] &&
            row.writes.first?.output.stem == row.anchor?.files.first?.stem
    })
    let result = plan.simulatedResult(recommended)
    let before = Set(plan.destination.copies.flatMap(\.files))
    let after = Set(result.copies.flatMap(\.files))
    let added = after.subtracting(before)
    precondition(before.isSubset(of:after) && added.count == preview.files)
    precondition(added == Set(preview.chosen.flatMap { $0.writes.map(\.output) }))
    precondition(added.reduce(Int64(0)) { $0 + $1.size } == preview.bytes)
    precondition(added.filter { $0.ext == "XMP" }.count == 2)
    var updated = library
    updated.updateSource(result)
    precondition(updated.assets().count == library.assets().count + preview.fresh)
    print("PASS · nine demo rows yield two new assets, two XMP supplements, four duplicates and one blocked conflict")

    let one = fills[0]
    let justOne = ImportSummary(rows:rows,selected:Set([one.id,one.id,UUID()]))
    precondition(justOne.chosen.map(\.id) == [one.id] && justOne.untouched == 8)
    precondition(justOne.fresh == 0 && justOne.fills == 1 && justOne.files == 1)
    precondition(justOne.bytes == one.writes[0].part.size && justOne.actions != preview.actions)
    let all = ImportSummary(rows:rows,selected:Set(rows.map(\.id)))
    precondition(Set(all.chosen.map(\.id)) == recommended && all.actions == preview.actions)
    precondition(all.bytes == preview.bytes && all.files == preview.files && all.untouched == 5)
    let replay = ImportPlan.sample(updated,year:2026)!.rows
    precondition(!replay.contains(where:\.recommended))
    for empty in [ImportSummary(rows:rows,selected:[]),
                  ImportSummary(rows:rows,selected:Set(rows.filter { !$0.allowed }.map(\.id))),
                  ImportSummary(rows:replay,selected:recommended)] {
        precondition(empty.chosen.isEmpty && empty.untouched == rows.count)
        precondition(empty.fresh == 0 && empty.fills == 0 && empty.manual == 0 && empty.replicas == 0)
        precondition(empty.files == 0 && empty.bytes == 0 && empty.actions != preview.actions)
    }
    print("PASS · selection changes, blocked rows, repeated selection IDs and stale IDs on rescan never inflate import totals")

    let originals = rows.filter { $0.kind == .fresh }
    let replica = ImportRow(incoming:originals[0].incoming,kind:.replica,detail:"已有副本",writes:originals[0].writes)
    let manual = ImportRow(incoming:originals[1].incoming,kind:.review,detail:"人工确认",writes:originals[1].writes)
    let removed = ImportRow(incoming:one.incoming,kind:.removed,detail:"已标记删除")
    let optional = [replica,manual,removed]
    let picked = ImportSummary(rows:optional,selected:Set(optional.map(\.id)))
    precondition(picked.chosen.count == 2 && picked.replicas == 1 && picked.manual == 1)
    precondition(picked.fresh == 0 && picked.fills == 0 && picked.untouched == 1)
    precondition(picked.files == 2 && picked.bytes == replica.bytes + manual.bytes)
    precondition(!picked.actions.isEmpty && picked.actions != preview.actions)
    print("PASS · elective replicas and manually approved rows count separately from new material and removed rows")

    let groups = ImportSection.make(rows,selected:recommended,report:nil)
    precondition(groups.map(\.id) == [.included,.skipped] && groups.map(\.count) == [4,5])
    precondition(groups[0].groups.map(\.category) == [.fresh,.fill])
    precondition(groups[1].groups.map(\.category) == [.duplicate,.blocked])
    let conflict = groups[1].groups[1].rows[0]
    let edited = ImportSection.make(rows,selected:[one.id,conflict.id],report:nil)
    precondition(edited.map(\.count) == [1,8] && edited[0].groups[0].rows[0].id == one.id)
    let split = ImportSection.make(optional+[conflict],selected:[],report:nil)
    precondition(split.count == 1 && split[0].groups.map(\.category) == [.replica,.manual,.blocked,.removed])
    let cancelled = ImportReport(finished:[one.id],errors:[originals[0].id:"硬盘已断开"],cancelled:true)
    let partial = ImportSection.make(rows,selected:recommended,report:cancelled)
    precondition(partial.map(\.id) == [.completed,.failed,.pending,.skipped] && partial.map(\.count) == [1,1,2,5])
    let partition = partial.flatMap(\.groups).flatMap(\.rows).map(\.id)
    precondition(Set(partition) == Set(rows.map(\.id)) && partition.count == rows.count)
    print("PASS · preview groups separate conflicts from optional review, cancellation retains disjoint result groups")
}
