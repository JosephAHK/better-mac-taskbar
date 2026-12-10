import AppKit

/// One place every app icon on the bar comes from, so a pinned app looks the same
/// closed and running.
///
/// macOS 26 draws an app that ships only a legacy `.icns` (no asset-catalog icon,
/// i.e. no `CFBundleIconName`) shrunk onto a grey-white rounded plate, the "legacy
/// icon" treatment. Which sizes get the plate depends on the bundle's
/// registration: at the bar's 1x 32px size Slack, Cursor and a dev build of Murmur
/// come back plated, while a second registered copy of the same Murmur, with a
/// byte-identical icns, comes back clean. Running buttons used to take
/// `NSRunningApplication.icon` (the running copy) and pinned ones
/// `NSWorkspace.icon(forFile:)` on whichever copy LaunchServices prefers, so
/// launching a pinned app could swap its full icon for a plated one.
///
/// For legacy-icon apps we load the bundle's own `.icns`, which is the full art
/// with no plate. Asset-catalog apps go through `NSWorkspace` as before, since
/// their `.icns` (when present) is only a stale fallback.
enum AppIcons {
    private static let lock = NSLock()
    private static var cache: [String: NSImage] = [:]

    /// The icon of the app with this bundle id, as LaunchServices resolves it.
    static func icon(forBundleID bundleID: String) -> NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map(icon(forBundleURL:))
    }

    /// A window's app icon: the running process's own bundle, else the registered one.
    static func icon(pid: pid_t, bundleID: String?) -> NSImage? {
        let running = NSRunningApplication(processIdentifier: pid)
        if let url = running?.bundleURL { return icon(forBundleURL: url) }
        return bundleID.flatMap(icon(forBundleID:)) ?? running?.icon
    }

    static func icon(forBundleURL url: URL) -> NSImage {
        let iconURL = legacyIconFile(in: url)
        // Keyed on the icns's modification date too, so an app updated while the
        // bar runs picks up its new icon.
        let stamp = iconURL
            .flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            .map { "\($0.timeIntervalSince1970)" } ?? ""
        let key = url.path + "|" + stamp
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit }
        lock.unlock()

        let image = iconURL.flatMap { NSImage(contentsOf: $0) }
            ?? NSWorkspace.shared.icon(forFile: url.path)
        lock.lock()
        cache[key] = image
        lock.unlock()
        return image
    }

    /// The bundle's `.icns` when that is its only icon; nil for asset-catalog apps.
    private static func legacyIconFile(in bundleURL: URL) -> URL? {
        guard let info = Bundle(url: bundleURL)?.infoDictionary,
              info["CFBundleIconName"] == nil,
              var name = info["CFBundleIconFile"] as? String, !name.isEmpty
        else { return nil }
        if (name as NSString).pathExtension.isEmpty { name += ".icns" }
        let file = bundleURL.appendingPathComponent("Contents/Resources").appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
}
