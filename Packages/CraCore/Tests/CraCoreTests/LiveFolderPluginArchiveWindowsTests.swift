import CraCore
import Foundation
import Testing

#if os(Windows)
/// Windows unpacks a plugin ZIP with its own bsdtar (System32\tar.exe), made here by the same tool.
struct LiveFolderPluginArchiveWindowsTests {
    private func fixture(nested: Bool) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent(nested ? "source/plugin" : "source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data(#"{"id":"test.zip","name":"ZIP Test","version":"1","apiVersion":1,"entry":"main.js","sessionOrigins":[]}"#.utf8)
            .write(to: source.appendingPathComponent("manifest.json"))
        try Data("return {};".utf8).write(to: source.appendingPathComponent("main.js"))
        let tar = Process()
        let windows = ProcessInfo.processInfo.environment["SystemRoot"] ?? #"C:\Windows"#
        tar.executableURL = URL(fileURLWithPath: windows + #"\System32\tar.exe"#)
        tar.currentDirectoryURL = root.appendingPathComponent("source")
        let zip = root.appendingPathComponent("plugin.zip").withUnsafeFileSystemRepresentation { String(cString: $0!) }
        tar.arguments = ["-a", "-c", "-f", zip] + (nested ? ["plugin"] : ["manifest.json", "main.js"])
        try tar.run()
        tar.waitUntilExit()
        #expect(tar.terminationStatus == 0)
        return root
    }

    @Test(arguments: [false, true]) func extractsPackageAndRemovesTemporaryFiles(nested: Bool) throws {
        let root = try fixture(nested: nested)
        defer { try? FileManager.default.removeItem(at: root) }
        var archive: LiveFolderPluginArchive? = try LiveFolderPluginArchive(url: root.appendingPathComponent("plugin.zip"))
        let directory = try #require(archive?.package.directory)
        #expect(archive?.package.manifest.id == "test.zip")
        #expect(archive?.package.script == "return {};")
        archive = nil
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }
}
#endif
