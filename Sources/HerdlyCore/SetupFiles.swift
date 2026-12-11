import Foundation

/// Why setup won't read or write what sits at a path, shared by both installers and by detection so the
/// preview, Configure and Undo give the same reason.
public enum SetupFileRefusal {
    /// Nil when nothing is there or it is a regular file. The path itself is inspected, never a link's
    /// target, so a link to a missing file is a link, not a missing file.
    public static func reason(at url: URL, fileManager: FileManager = .default) -> String? {
        guard let type = (try? fileManager.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType else { return nil }
        switch type {
        case .typeRegular: return nil
        case .typeSymbolicLink:
            return "\(url.lastPathComponent) is a symbolic link, which Herdly doesn't edit; it was not changed."
        case .typeDirectory: return "\(url.lastPathComponent) is a directory; it was not changed."
        default: return "\(url.lastPathComponent) is not a regular file; it was not changed."
        }
    }
}

/// The format of an install record (`install.json`). Records written before formats were numbered have no
/// version and the same fields as version 1. Raise `current` only when an older Herdly would misread a
/// new record; adding an optional field doesn't need it.
///
/// A record declares this as its first property, so another version is reported before any other field
/// of a format this build doesn't know is decoded.
struct InstallRecordFormat: Codable, Equatable {
    static let current = InstallRecordFormat()
    private static let version = 1

    private init() {}

    init(from decoder: Decoder) throws {
        let found = try? decoder.singleValueContainer().decode(Int.self)
        guard found == Self.version else { throw UnknownInstallRecordFormat(version: found) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Self.version)
    }
}

struct UnknownInstallRecordFormat: Error {
    /// Nil when the record's version isn't a number.
    let version: Int?

    func message(agent: String) -> String {
        "Herdly's \(agent) setup record has a format this version of Herdly doesn't know"
            + (version.map { " (\($0))" } ?? "") + "; nothing was changed. Update Herdly, then try again."
    }
}
