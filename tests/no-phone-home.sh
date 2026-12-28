#!/bin/bash
# Behaviour check without XCTest: build the app sources with a test entry point
# and count requests the updater makes to a loopback manifest server.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
work="$root/.harness"
mkdir -p "$work"
rsync -a --delete --exclude .build --exclude Tests "$root/macos/" "$work/macos/"
rsync -a --delete "$root/tailrtc/" "$work/tailrtc/"
rsync -a --delete "$root/shared/" "$work/shared/"
rsync -a --delete "$root/web/" "$work/web/"
sed -i '' 's/^@main$//' "$work/macos/Sources/TailRemote/App.swift"
perl -0pi -e 's/,\s*\.testTarget\([^\n]*\)//' "$work/macos/Package.swift"
cat > "$work/macos/Sources/TailRemote/Harness.swift" <<'SWIFT'
import Foundation

final class Hits: @unchecked Sendable {
    private let lock = NSLock()
    private var paths: [String] = []
    func add(_ p: String) { lock.lock(); paths.append(p); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return paths }
}

@main
struct Harness {
    @MainActor static func main() async throws {
        let hits = Hits()
        let server = TailHTTPServer(host: "127.0.0.1", port: 0)
        let task = Task {
            try await server.run { request in
                hits.add(request.path)
                return HostResponse(status: 404, type: "text/plain", body: Data())
            }
        }
        try await server.waitUntilListening()
        let port = await server.listeningPort!
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("quiet-\(UUID()).app")
        let macos = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": "com.reddawn.tailremote",
                                   "CFBundleExecutable": "TailRemote",
                                   "CFBundleShortVersionString": "2.3.0",
                                   "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        let executable = macos.appendingPathComponent("TailRemote")
        try Data("#!/bin/sh\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let updater = AppUpdater(
            manifestURL: URL(string: "http://127.0.0.1:\(port)/latest.json")!,
            executableURLProvider: { executable })
        updater.checkForUpdates(manual: false, showAlerts: false)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        updater.startAutomaticChecks()
        try await Task.sleep(nanoseconds: 8_000_000_000)
        await server.stop(); task.cancel()
        try? FileManager.default.removeItem(at: app)
        print("manifest requests: \(hits.all)")
        exit(hits.all.isEmpty ? 0 : 1)
    }
}
SWIFT
cd "$work/macos"
swift build -q --product TailRemote 2>&1 | grep -E 'error' | head -20 || true
"$(swift build --show-bin-path)/TailRemote"
