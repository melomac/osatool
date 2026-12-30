import Foundation
@testable import OSAToolbox
import Testing

/**
 The readers look at every file that they are given, and what they
 found comes back with the rank of its file: the caller can put it in
 the order of the files, whichever reader ended first.
 */
@Test func `the readers give what they found with the rank of each file`() {
    let readers = FolderReaders<Int, Int>(readers: 8, slowDiskReaders: 8) { $0 % 2 == 0 ? $0 * 10 : nil }
    var found: [(rank: Int, value: Int)] = []
    for file in 0 ..< 2000 {
        found += readers.give(file).found
    }
    let last = readers.finish()
    found += last.found
    #expect(last.earliest == nil)
    #expect(found.allSatisfy { $0.value == $0.rank * 10 })
    #expect(found.map(\.rank).sorted() == Array(stride(from: 0, to: 2000, by: 2)))
}

/**
 The caller is told the first file that no reader has ended. Here the
 first file waits, and the readers end the files after it.
 */
@Test func `the readers tell the first file that is not done`() {
    let gate = DispatchSemaphore(value: 0)
    let readers = FolderReaders<Int, Int>(readers: 4, slowDiskReaders: 4) { file in
        if file == 0 {
            gate.wait()
        }
        return file
    }
    var found: [Int] = []
    for file in 0 ..< 500 {
        let news = readers.give(file)
        #expect(news.earliest == 0)
        found += news.found.map(\.value)
    }
    #expect(!found.contains(0))
    gate.signal()
    let last = readers.finish()
    #expect(last.earliest == nil)
    #expect((found + last.found.map(\.value)).sorted() == Array(0 ..< 500))
}

/**
 A caller that stops takes away the files that wait. Here two readers
 each hold a file, and the ten files after them are never looked at.
 */
@Test func `the readers leave the files that wait when the caller stops`() {
    let gate = DispatchSemaphore(value: 0)
    let readers = FolderReaders<Int, Int>(readers: 2, slowDiskReaders: 2) { file in
        gate.wait()
        return file
    }
    for file in 0 ..< 12 {
        #expect(readers.give(file).found.isEmpty)
    }
    readers.leaveTheRest()
    for _ in 0 ..< 12 {
        gate.signal()
    }
    let last = readers.finish()
    #expect(last.earliest == nil)
    #expect(last.found.count <= 2)
    #expect(last.found.allSatisfy { $0.value < 12 })
}

/** What the looks of a test tell of the threads that ran them. */
private final class Looks: @unchecked Sendable {
    private let lock = NSLock()
    private var running = 0
    /** The largest number of looks that ran at the same time. */
    private(set) var most = 0
    /** The threads that were told with `tellThread()`. */
    private(set) var threads = Set<ObjectIdentifier>()

    /** Runs `body` as one look. */
    func look(_ body: () -> Void) {
        self.lock.lock()
        self.running += 1
        self.most = max(self.most, self.running)
        self.lock.unlock()
        body()
        self.lock.lock()
        self.running -= 1
        self.lock.unlock()
    }

    func tellThread() {
        self.lock.lock()
        self.threads.insert(ObjectIdentifier(Thread.current))
        self.lock.unlock()
    }
}

/**
 The looks of a fast disk have `readers` threads and no more, however
 many files wait. Here no look is ever slow.
 */
@Test func `the readers of a fast disk are the usual number`() {
    let looks = Looks()
    let readers = FolderReaders<Int, Int>(readers: 2, slowDiskReaders: 6, slowLook: .max) { _ in
        looks.look { usleep(200) }
        return nil
    }
    for file in 0 ..< 400 {
        _ = readers.give(file)
    }
    _ = readers.finish()
    #expect(looks.most == 2)
}

/**
 A slow disk gets more readers: after the first looks, which two
 readers time, six of them work. A look takes one millisecond here, and
 a tenth of it is slow.
 */
@Test func `the readers of a slow disk are more`() {
    let looks = Looks()
    let readers = FolderReaders<Int, Int>(readers: 2, slowDiskReaders: 6, slowLook: 100_000) { _ in
        looks.look { usleep(1000) }
        return nil
    }
    for file in 0 ..< 600 {
        _ = readers.give(file)
    }
    _ = readers.finish()
    #expect(looks.most == 6)
}

/**
 The readers that a slow disk got end when the looks are fast again.
 Here the first 300 looks are slow, and the others take no time: two
 threads at most run the last thousand.
 */
@Test func `the readers of a slow disk end when the looks are fast again`() {
    let looks = Looks()
    let readers = FolderReaders<Int, Int>(readers: 2, slowDiskReaders: 6, slowLook: 100_000) { file in
        if file < 300 {
            looks.look { usleep(1000) }
        } else if file >= 4000 {
            looks.tellThread()
        }
        return nil
    }
    for file in 0 ..< 5000 {
        _ = readers.give(file)
    }
    _ = readers.finish()
    #expect(looks.most == 6)
    #expect(looks.threads.count <= 2)
}
