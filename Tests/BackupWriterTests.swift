import Foundation
import CryptoKit

func exerciseBackupWriter(_ temp:URL) throws {
    precondition(PreviewMounts.physicalPath("/tmp/album/a.jpg") == "/private/tmp/album/a.jpg")
    precondition(PreviewMounts.physicalPath("/var/folders/a.jpg") == "/private/var/folders/a.jpg")
    precondition(PreviewMounts.physicalPath("/private/tmp/a.jpg") == "/private/tmp/a.jpg")
    precondition(PreviewMounts.physicalPath("/Volumes/NAS/tmp/a.jpg") == "/Volumes/NAS/tmp/a.jpg")
    let root = try DirectoryIdentity(temp.path)
    let bytes = Data("local fixture".utf8)
    let hash = SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined()
    let file = Component(ext:"JPG",size:Int64(bytes.count),hash:hash,file:"folder/image.jpg")
    let path = temp.appendingPathComponent(file.file)
    func write() throws {
        try BackupWriter.publish(file,to:root) { handle in try handle.write(contentsOf:bytes) }
    }
    try write()
    try write()
    let base = try root.openCurrent()
    defer { close(base) }
    let stamp = try BackupWriter.check(file,base:base,device:root.device)
    try FileManager.default.removeItem(at:path)
    var recorded = file
    recorded.scanStamp = stamp
    do { _ = try BackupWriter.check(recorded,base:base,device:root.device); preconditionFailure("trusted missing file") } catch {}
    try write()

    let journal = BackupJournal(folder:temp.appendingPathComponent("receipts"))
    let leftover = "folder/.kept-"+UUID().uuidString
    let foreign = "folder/.kept-"+UUID().uuidString
    let partial = temp.appendingPathComponent(leftover)
    let other = temp.appendingPathComponent(foreign)
    try bytes.write(to:partial)
    try bytes.write(to:other)
    let handle = try FileHandle(forReadingFrom:partial)
    _ = try journal.record(leftover,fd:handle.fileDescriptor,direct:false)
    try handle.close()
    try journal.recover(root)
    precondition(!FileManager.default.fileExists(atPath:partial.path))
    let untouched = try Data(contentsOf:other)
    precondition(untouched == bytes)
    let second = try FileHandle(forReadingFrom:other)
    _ = try journal.record(foreign,fd:second.fileDescriptor,direct:false)
    try second.close()
    try Data("replacement".utf8).write(to:other,options:.atomic)
    try journal.recover(root)
    let replacement = try Data(contentsOf:other)
    precondition(replacement == Data("replacement".utf8))
    try FileManager.default.removeItem(at:other)
    // SMB reserves the final name. A receipt must only remove a still-hidden
    // interrupted write, even if the app stopped just after unhiding the file.
    let direct = temp.appendingPathComponent("folder/direct.jpg")
    for published in [true,false] {
        try bytes.write(to:direct)
        let output = try FileHandle(forWritingTo:direct)
        try ImportSession.setHidden(true,fd:output.fileDescriptor)
        _ = try journal.record("folder/direct.jpg",fd:output.fileDescriptor,direct:true)
        if published { try ImportSession.setHidden(false,fd:output.fileDescriptor) }
        try output.close()
        try journal.recover(root)
        precondition(FileManager.default.fileExists(atPath:direct.path) == published)
        if published { try FileManager.default.removeItem(at:direct) }
    }
    var aborted = file
    aborted.file = "folder/aborted.jpg"
    do {
        try BackupWriter.publish(aborted,to:root) { handle in
            try handle.write(contentsOf:bytes)
            throw CancellationError()
        }
        preconditionFailure("published incomplete copy")
    } catch is CancellationError {}
    let afterCancel = try FileManager.default.contentsOfDirectory(atPath:path.deletingLastPathComponent().path)
    precondition(afterCancel == ["image.jpg"])
    try Data(repeating:0,count:bytes.count).write(to:path,options:.atomic)
    do { _ = try BackupWriter.check(recorded,base:base,device:root.device); preconditionFailure("trusted same-size change") } catch {}
    try Data("other".utf8).write(to:path)
    do { try write(); preconditionFailure("overwrote conflict") } catch {}
    let remaining = try Data(contentsOf:path)
    precondition(remaining == Data("other".utf8))
    try FileManager.default.createSymbolicLink(atPath:temp.appendingPathComponent("redirect").path,withDestinationPath:temp.path)
    var link = file
    link.file = "redirect/wrong.jpg"
    do { try BackupWriter.publish(link,to:root) { _ in }; preconditionFailure("followed link") } catch {}
}
