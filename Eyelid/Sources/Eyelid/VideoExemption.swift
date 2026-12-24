import AppKit
import IOKit
import IOKit.pwr_mgt

/// Which apps are asking macOS to keep the display awake (video, slides),
/// read from the same power assertion table `pmset -g assertions` prints.
///
/// The key naming the process an assertion is held on behalf of is private,
/// so an assertion is always attributed to the process holding it.
enum VideoExemption {
    // Spelled out because IOKit declares these as CFSTR macros, which Swift
    // does not reliably import.
    private static let typeKey = "AssertType"
    private static let levelKey = "AssertLevel"
    private static let processNameKey = "Process Name"
    private static let levelOn = 255
    private static let displayTypes: Set<String> = ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"]
    private static let systemDaemons: Set<String> = ["coreaudiod", "powerd", "windowserver"]

    /// Polled once a second: only processes holding a display assertion are
    /// looked up.
    static func keepAwakeApps() -> [AppItem] {
        apps(from: copyAssertions(), ownPID: ProcessInfo.processInfo.processIdentifier, resolve: resolve)
    }

    static func blockingApp(in apps: [AppItem], ignoring: [String]) -> AppItem? {
        let ignored = Set(ignoring.map { $0.lowercased() })
        return apps.first { !ignored.contains($0.id.lowercased()) }
    }

    /// `resolve` gets the pid and the process name recorded in its assertion.
    static func apps(
        from assertions: [Int32: [[String: Any]]],
        ownPID: Int32,
        resolve: (Int32, String?) -> AppItem?
    ) -> [AppItem] {
        var found: [String: AppItem] = [:]
        // Ordered so that the name kept for a duplicated id is stable.
        for (pid, entries) in assertions.sorted(by: { $0.key < $1.key }) where pid != ownPID {
            guard let entry = entries.first(where: keepsDisplayAwake) else { continue }
            let processName = entry[processNameKey] as? String
            if let processName, systemDaemons.contains(processName.lowercased()) { continue }
            guard let resolved = resolve(pid, processName) else { continue }
            let app = foldingHelper(resolved)
            guard !systemDaemons.contains(app.id.lowercased()), found[app.id] == nil else { continue }
            found[app.id] = app
        }
        return found.values.sorted { a, b in
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }

    private static func keepsDisplayAwake(_ entry: [String: Any]) -> Bool {
        guard let type = entry[typeKey] as? String, displayTypes.contains(type) else { return false }
        return (entry[levelKey] as? NSNumber)?.intValue == levelOn
    }

    /// "com.google.Chrome.helper.Renderer" / "Google Chrome Helper (Renderer)"
    /// counts as Chrome, so ignoring the app covers its helpers.
    static func foldingHelper(_ app: AppItem) -> AppItem {
        var id = app.id
        var name = app.name
        if let range = id.range(of: ".helper", options: .caseInsensitive) {
            id = String(id[..<range.lowerBound])
        }
        if let range = name.range(of: " Helper"), range.lowerBound > name.startIndex {
            name = String(name[..<range.lowerBound])
        }
        return AppItem(id: id, name: name)
    }

    private static func resolve(pid: Int32, processName: String?) -> AppItem? {
        if let app = NSRunningApplication(processIdentifier: pid), let id = app.bundleIdentifier {
            return AppItem(id: id, name: app.localizedName ?? processName ?? id)
        }
        guard let name = processName ?? procName(pid), !name.isEmpty else { return nil }
        return AppItem(id: name, name: name)
    }

    private static func procName(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func copyAssertions() -> [Int32: [[String: Any]]] {
        var unmanaged: Unmanaged<CFDictionary>?
        let status = IOPMCopyAssertionsByProcess(&unmanaged)
        // Taken before checking the status so a returned dictionary is released.
        let dictionary = unmanaged?.takeRetainedValue() as? [AnyHashable: Any]
        guard status == kIOReturnSuccess, let dictionary else { return [:] }

        var result: [Int32: [[String: Any]]] = [:]
        for (key, value) in dictionary {
            guard let pid = (key.base as? NSNumber)?.int32Value,
                  let entries = value as? [[String: Any]] else { continue }
            result[pid] = entries
        }
        return result
    }
}
