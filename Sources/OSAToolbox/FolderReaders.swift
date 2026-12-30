import Foundation

/**
 The threads that look at the files of a folder, while the caller walks
 the folder.

 The work on one file is a wait for the disk: open the file, read its
 first and its last bytes. One thread waits for each file in turn.
 Several threads wait at the same time, and a disk answers several
 requests together:

 ```
 the caller             the queue       the readers
 walks the folder  ──▶  a few files ──▶ each one takes a file and looks at it
 give(file)                                       │
     ▲                                            ▼
     └────────── what the readers found since the last call
 ```

 **The queue is short:** The caller waits when it is full. So the walk
 stays a few files before the readers, and a folder of any size takes
 the same memory.

 **A reader starts when it is needed:** a file is given, no reader is
 free, and more files wait than there are readers. A bundle of ten
 files starts one or two threads. A large folder starts `readers` of
 them.

 **A slow disk gets more readers:** A hard disk, or a disk of another
 computer, answers after some milliseconds, and it answers 16 readers
 sooner than 6. A solid-state disk answers in less than a millisecond.
 More readers then only wait for each other in the system, and the
 search takes longer. So each look is timed, and more than `readers`
 threads work only while the last looks were slow (`slowLook`):
 `slowDiskReaders` at most. They end when the looks are fast again,
 as they are for the part of a folder that is in memory.

 **What was found comes back to the caller:** `give` and `finish`
 return it, so the caller alone keeps the result, and no lock is needed
 around it. Each thing that was found has the rank of its file in the
 walk: the caller can put the result in the order of the walk, whichever
 reader ended first.

 The caller must call `finish()`: the readers wait for it to end.
 */
final class FolderReaders<File: Sendable, Found: Sendable>: @unchecked Sendable {
    /** What the readers found since the last call, and where they are in the walk. */
    struct News {
        /** What was found, with the rank of each file. A file that gave nothing is not here. */
        var found: [(rank: Int, value: Found)] = []
        /**
         The first file of the walk that no reader has ended yet.
         `nil` when every file that was given is done: what the walk
         gives next comes after all of them.
         */
        var earliest: File?
    }

    /** Guards everything below. The caller waits on it for room, a reader for a file, `finish()` for the readers. */
    private let condition = NSCondition()
    private let usualReaders: Int
    private let slowDiskReaders: Int
    private let slowLook: UInt64
    private let capacity: Int
    private let look: @Sendable (File) -> Found?
    private let priority = Thread.current.qualityOfService
    /** The files that no reader took yet, each with its rank in the walk. */
    private var waiting: [(rank: Int, file: File)] = []
    /** The files that were given and that no reader has ended, by rank. */
    private var pending: [Int: File] = [:]
    /** No file before this rank is in `pending`. */
    private var earliest = 0
    /** How many files were given: the rank of the next one. */
    private var given = 0
    /** The readers that were started and did not end. */
    private var readers = 0
    /** The readers that wait for a file. */
    private var free = 0
    /** The caller waits for room in the queue. */
    private var callerWaits = false
    /** The time of the last looks, in nanoseconds, and how many they are: `lookWindow` at most. */
    private var lookTime: UInt64 = 0
    private var looks = 0
    /** The looks of the last window were slow. */
    private var isSlow = false
    private var isFinished = false
    private var found: [(rank: Int, value: Found)] = []

    /**
     - `readers`: how many threads look at files at the same time.
     - `slowDiskReaders`: how many do when the looks are slow. Not
       fewer than `readers`.
     - `slowLook`: the looks are slow when one takes more than this on
       average, in nanoseconds.
     - `look`: the work on one file. It returns `nil` for a file that
       gives nothing.
     */
    init(readers: Int, slowDiskReaders: Int, slowLook: UInt64 = 2_000_000, look: @escaping @Sendable (File) -> Found?) {
        self.usualReaders = max(readers, 1)
        self.slowDiskReaders = max(slowDiskReaders, self.usualReaders)
        self.slowLook = slowLook
        self.capacity = max(64, 2 * self.slowDiskReaders)
        self.look = look
    }

    /** How many readers can work now. The caller holds the lock. */
    private var wantedReaders: Int {
        self.isSlow ? self.slowDiskReaders : self.usualReaders
    }

    /**
     Gives a file to the readers, and returns what they found since
     the last call. Waits when the queue is full.
     */
    func give(_ file: File) -> News {
        self.condition.lock()
        defer { self.condition.unlock() }
        if self.waiting.count == self.capacity {
            // The caller comes back when half of the queue is free, and it then gives many files for one wait:
            // a wait for each file would be two changes of thread for each file.
            self.callerWaits = true
            while self.waiting.count > self.capacity / 2 {
                self.condition.wait()
            }
            self.callerWaits = false
        }
        self.waiting.append((self.given, file))
        self.pending[self.given] = file
        self.given += 1
        if self.free == 0, self.readers < self.wantedReaders, self.waiting.count > self.readers {
            self.readers += 1
            let thread = Thread { self.read() }
            thread.qualityOfService = self.priority
            thread.start()
        }
        if self.free > 0 {
            self.condition.signal()
        }
        return self.news()
    }

    /**
     Takes away the files that no reader took yet: they are not looked
     at. A reader still ends the file that it has.
     */
    func leaveTheRest() {
        self.condition.lock()
        defer { self.condition.unlock() }
        for (rank, _) in self.waiting {
            self.pending[rank] = nil
        }
        self.waiting = []
    }

    /** Waits for the readers to end, and returns what they found since the last call. */
    func finish() -> News {
        self.condition.lock()
        defer { self.condition.unlock() }
        self.isFinished = true
        self.condition.broadcast()
        while self.readers > 0 {
            self.condition.wait()
        }
        return self.news()
    }

    /** Takes what was found. The caller holds the lock. */
    private func news() -> News {
        while self.earliest < self.given, self.pending[self.earliest] == nil {
            self.earliest += 1
        }
        let news = News(found: self.found, earliest: self.pending[self.earliest])
        self.found = []
        return news
    }

    /**
     The work of one reader: it takes a file and looks at it, until
     `finish()` is called and no file waits. A reader that was started
     for a slow disk also ends when the looks are fast again.
     */
    private func read() {
        self.condition.lock()
        while self.readers <= self.wantedReaders {
            while self.waiting.isEmpty, !self.isFinished {
                self.free += 1
                self.condition.wait()
                self.free -= 1
            }
            guard !self.waiting.isEmpty else {
                break
            }
            let next = self.waiting.removeFirst()
            if self.callerWaits, self.waiting.count <= self.capacity / 2 {
                self.condition.broadcast()
            }
            self.condition.unlock()
            let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            let value = self.look(next.file)
            let time = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start
            self.condition.lock()
            self.pending[next.rank] = nil
            if let value {
                self.found.append((next.rank, value))
            }
            self.lookTime += time
            self.looks += 1
            if self.looks == lookWindow {
                self.isSlow = self.lookTime / UInt64(lookWindow) > self.slowLook
                self.lookTime = 0
                self.looks = 0
            }
        }
        self.readers -= 1
        self.condition.broadcast()
        self.condition.unlock()
    }
}

/** How many looks the readers of a folder time before they tell if the disk is slow. */
private let lookWindow = 64
