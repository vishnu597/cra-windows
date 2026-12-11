import CraCore
import Foundation
import Testing

struct WindowsUpdateTests {
    @Test func onlyReleaseBuildsHaveAVersion() {
        #expect(WindowsUpdate.installedVersion("0.1.2\r\n") == "0.1.2")
        #expect(WindowsUpdate.installedVersion("1.0") == "1.0")
        #expect(WindowsUpdate.installedVersion(nil) == nil)
        #expect(WindowsUpdate.installedVersion("  ") == nil)
        #expect(WindowsUpdate.installedVersion("0.0.1234") == nil, "CI's test builds")
        #expect(WindowsUpdate.installedVersion("dev") == nil)
        #expect(WindowsUpdate.installedVersion("1..2") == nil)
    }

    @Test func theNewestNewerReleaseIsOffered() {
        let feed = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <item><title>Cra 0.1.9</title><sparkle:version>0.1.9</sparkle:version><sparkle:shortVersionString>0.1.9</sparkle:shortVersionString>
              <enclosure url="https://example.com/Cra-0.1.9-Setup.exe" type="application/octet-stream"/></item>
            <item><title>Cra 0.1.10</title><sparkle:version>0.1.10</sparkle:version><sparkle:shortVersionString>0.1.10</sparkle:shortVersionString>
              <enclosure url="https://example.com/Cra-0.1.10-Setup.exe" type="application/octet-stream"/></item>
          </channel>
        </rss>
        """
        let releases = AppcastRelease.parse(Data(feed.utf8))
        #expect(releases.count == 2)
        #expect(WindowsUpdate.available(in: releases, installed: "0.1.9")?.archiveURL == "https://example.com/Cra-0.1.10-Setup.exe")
        #expect(WindowsUpdate.available(in: releases, installed: "0.1.10") == nil)
        #expect(WindowsUpdate.available(in: releases, installed: "0.2.0") == nil)
        #expect(WindowsUpdate.available(in: [], installed: "0.1.0") == nil)
    }

    @Test func looksEveryEightHours() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(WindowsUpdate.isDue(lastCheck: nil, now: now))
        #expect(!WindowsUpdate.isDue(lastCheck: now.addingTimeInterval(-3600), now: now))
        #expect(WindowsUpdate.isDue(lastCheck: now.addingTimeInterval(-8 * 3600), now: now))
        #expect(WindowsUpdate.isDue(lastCheck: now.addingTimeInterval(60), now: now), "a clock set back")
    }

    @Test func theInstallerRunsQuietlyAndOpensCraAgain() {
        #expect(WindowsUpdate.installerArguments.contains("/SILENT"))
        #expect(WindowsUpdate.installerArguments.contains("/relaunch=1"))
        #expect(WindowsUpdate.installerFileName(version: "0.1.2") == "Cra-0.1.2-Setup.exe")
        #expect(WindowsUpdate.feedURL.hasSuffix("/releases/latest/download/appcast-windows.xml"))
    }
}
