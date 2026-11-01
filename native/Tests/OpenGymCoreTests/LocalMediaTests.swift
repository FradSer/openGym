// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Testing
@testable import OpenGymCore
struct LocalMediaTests {
    let jpeg=Data([0xff,0xd8,0xff,1,2,3])
    @Test func mediaPersistsAndEditsWithoutRemovingOriginalFiles()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString);defer{try? FileManager.default.removeItem(at:root)}
        let store=try LocalMediaLibrary(directory:root)
        let a=try store.add(owner:"workout:one",data:jpeg,kind:"image")
        let b=try store.add(owner:"workout:one",data:jpeg,kind:"image")
        try store.setCover(id:b.id);try store.setCaption(id:b.id,text:"fixture")
        #expect(store.list(owner:"workout:one").first?.id==b.id)
        let removed=try store.remove(id:a.id)
        #expect(FileManager.default.fileExists(atPath:root.appendingPathComponent(a.file).path))
        try store.restore(removed)
        let reopened=try LocalMediaLibrary(directory:root)
        #expect(reopened.items.count==2)
        #expect(reopened.items.first?.caption=="fixture")
    }
    @Test func rejectsBadBytesCapsAndMissingReplacement()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString);defer{try? FileManager.default.removeItem(at:root)}
        let store=try LocalMediaLibrary(directory:root)
        #expect(throws:GymError.self){try store.add(owner:"workout:x",data:Data("not image".utf8),kind:"image")}
        let a=try store.add(owner:"exercise:x",data:jpeg,kind:"image")
        #expect(throws:GymError.self){try store.add(owner:"exercise:x",data:jpeg,kind:"image")}
        #expect(throws:GymError.self){try store.add(owner:"exercise:x",data:jpeg,kind:"image",replacing:"missing")}
        let b=try store.add(owner:"exercise:x",data:jpeg,kind:"image",replacing:a.id)
        #expect(store.items.count==1 && store.items.first?.id==b.id)
        #expect(FileManager.default.fileExists(atPath:root.appendingPathComponent(a.file).path))
    }
    @Test func malformedManifestIsNotResetAndSymlinkNotOpened()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString);defer{try? FileManager.default.removeItem(at:root)}
        let store=try LocalMediaLibrary(directory:root)
        let a=try store.add(owner:"workout:x",data:jpeg,kind:"image")
        let url=try store.url(for:a);try FileManager.default.removeItem(at:url)
        try FileManager.default.createSymbolicLink(at:url,withDestinationURL:root.appendingPathComponent("index.json"))
        #expect(throws:GymError.self){try store.url(for:a)}
        try Data("bad".utf8).write(to:root.appendingPathComponent("index.json"))
        #expect(throws:(any Error).self){try LocalMediaLibrary(directory:root)}
        #expect(try String(contentsOf:root.appendingPathComponent("index.json"),encoding:.utf8)=="bad")
    }
    @Test func oversizedIndexAndChangedMediaAreRefusedBeforeRead()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString);defer{try? FileManager.default.removeItem(at:root)}
        let store=try LocalMediaLibrary(directory:root)
        let a=try store.add(owner:"workout:x",data:jpeg,kind:"image")
        try Data([0xff,0xd8,0xff,9]).write(to:root.appendingPathComponent(a.file))
        #expect(throws:GymError.self){try store.url(for:a)}
        let index=root.appendingPathComponent("index.json")
        let handle=try FileHandle(forWritingTo:index);try handle.truncate(atOffset:6*1024*1024);try handle.close()
        #expect(throws:GymError.self){try LocalMediaLibrary(directory:root)}
        #expect((try FileManager.default.attributesOfItem(atPath:index.path)[.size] as? NSNumber)?.intValue==6*1024*1024)
    }

}
