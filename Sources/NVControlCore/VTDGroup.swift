import Foundation

public enum VTDGroupMode: Sendable { case automatic, disabled, custom, driverDefault, unavailable }

extension DriverSettings {
    public var groupIDs: [String] {
        DriverCatalog.vtdGroup.map(\.id).filter { supportedIDs.contains($0) }
    }

    public func vtdMode(in text: String) -> VTDGroupMode {
        let modes = groupIDs.map { windowServerValue($0, in: text) }
        guard !modes.isEmpty else { return .unavailable }
        if modes.allSatisfy({ $0 == "applevtd" }) { return .automatic }
        if modes.allSatisfy({ $0 == "0" }) { return .disabled }
        if modes.allSatisfy({ $0 == nil }) { return .driverDefault }
        return .custom
    }

    /// Staging is an explicit action. Keep equivalent on-disk selectors intact,
    /// including those inherited from the non-user portion of nvrm610.conf.
    public func vtdOverrides(automatic: Bool) -> [String: String?] {
        guard let conf else { return [:] }
        var values: [String: String?] = [:]
        let target = automatic ? "applevtd" : "0"
        for key in groupIDs {
            if windowServerValue(key, in: conf) == target {
                values.updateValue(overrides[key], forKey: key)
                continue
            }
            let reset = ConfigEngine.confSetUserBlock(in: conf, key: key, value: nil)
            values.updateValue(windowServerValue(key, in: reset) == target ? nil : target, forKey: key)
        }
        return values
    }
}

/// Report selection at process initialization separately from subsequent activity.
public struct VTDLaunch: Equatable, Sendable {
    public let service: Int
    public let readable: Bool
    public let configured, supplied: UInt8

    init?(_ message: String) {
        guard let m = message.wholeMatch(of: /NVMTL_VTD_AUTO_V1 service=(-1|0|1) readable=([01]) configured=([0-9]+) supplied=([0-9]+)/),
              let service = Int(m.1), let configured = UInt8(m.3), let supplied = UInt8(m.4),
              configured & supplied == 0, supplied == 0 || (service == 1 && m.2 == "1") else { return nil }
        self.service = service
        readable = m.2 == "1"
        self.configured = configured
        self.supplied = supplied
    }

    static func read(_ records: [String?], boot: UUID, image: UUID, server: WindowServerSession) -> Self? {
        var match: Self?
        let decoder = JSONDecoder()
        let clock = WindowServerSession.logClock()
        for log in records.compactMap({ $0 }) {
            for line in log.split(separator: "\n") where line.contains(DriverSettings.vtdAutoMarker) {
                guard let event = try? decoder.decode(VTDEvidence.Event.self, from: Data(line.utf8)),
                      event.processID == server.pid, event.bootUUID == boot, event.senderImageUUID == image,
                      event.processImagePath?.hasSuffix("/WindowServer") == true,
                      let stamp = event.timestamp, let time = clock.date(from: stamp), time >= server.started,
                      let observation = Self(event.eventMessage) else { continue }
                if let match, match != observation { return nil }
                match = observation
            }
        }
        return match
    }
}
