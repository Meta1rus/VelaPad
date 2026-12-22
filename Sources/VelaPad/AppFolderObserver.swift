import Foundation
import CoreServices

/// Directory events are coalesced by macOS, so the catalog remains the source
/// of truth. No event history or individual file names are persisted.
@MainActor final class AppFolderObserver {
    private var stream: FSEventStreamRef?
    private var fallback: [DispatchSourceFileSystemObject] = []
    private var refresh: DispatchWorkItem?
    private var action: (() -> Void)?

    func start(_ directories: [URL], changed: @escaping () -> Void) {
        stop()
        action = changed
        let paths = directories.map(\.path) as CFArray
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer)
        let callback: FSEventStreamCallback = { _, info, count, raw, flags, _ in
            guard let info else { return }
            let paths = raw.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            for i in 0..<count {
                let mustScan = flags[i] & UInt32(kFSEventStreamEventFlagMustScanSubDirs |
                                                kFSEventStreamEventFlagRootChanged) != 0
                let path = String(cString: paths[i]).lowercased()
                let directoryMoved = flags[i] & UInt32(kFSEventStreamEventFlagItemIsDir) != 0 &&
                    flags[i] & UInt32(kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemRemoved) != 0
                guard mustScan || path.hasSuffix(".app") || path.contains(".app/contents/") || directoryMoved
                    else { continue }
                MainActor.assumeIsolated {
                    Unmanaged<AppFolderObserver>.fromOpaque(info).takeUnretainedValue().schedule()
                }
                break
            }
        }
        if let source = FSEventStreamCreate(nil, callback, &context, paths,
                                            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.18, flags) {
            FSEventStreamSetDispatchQueue(source, .main)
            if FSEventStreamStart(source) { stream = source; return }
            FSEventStreamInvalidate(source)
            FSEventStreamRelease(source)
        }
        for directory in directories {
            let fd = open(directory.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                eventMask: [.write, .rename, .delete, .extend], queue: .main)
            source.setEventHandler { [weak self] in self?.schedule() }
            source.setCancelHandler { Darwin.close(fd) }
            source.resume()
            fallback.append(source)
        }
    }

    private func schedule() {
        refresh?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.action?() }
        refresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    func stop() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
        fallback.forEach { $0.cancel() }
        fallback.removeAll()
        action = nil
        refresh?.cancel()
        refresh = nil
    }
}
