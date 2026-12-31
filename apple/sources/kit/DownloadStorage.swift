import Foundation
import RabbitEarsAPI

extension DownloadStore {
    /// The ledger at `file`: nil without one, a failure when this version cannot read it.
    nonisolated static func read(_ file: URL) async -> Result<DownloadLedger, any Error>? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return Result { try decoder.decode(DownloadLedger.self, from: data) }
    }

    func take(_ read: Result<DownloadLedger, any Error>?) {
        switch read {
        case .success(var saved)?:
            saved.keepOldInstallsKeepRules()
            ledger = saved
        case .failure?:
            // A ledger this version cannot read holds nothing; the files it described go.
            collect()
        case nil: break
        }
        // No one awaits the fetch a title was in once its process ends; the next keeps a file that
        // landed meanwhile, or resumes from the resume data.
        for (id, title) in ledger.titles {
            switch title.state {
            case .preparing, .downloading: ledger.titles[id]?.state = .pending
            default: break
            }
        }
    }

    /// Once the ledger the last launch wrote is in.
    func load() async { await loading?.value }

    /// Writes the ledger off the main actor, one write at a time, each
    /// taking in every change made before it starts.
    func save() {
        guard loading == nil else { return }
        unsaved = true
        guard writing == nil else { return }
        writing = Task {
            while unsaved {
                unsaved = false
                written = await Self.write(ledger, to: ledgerFile, unless: written)
            }
            writing = nil
        }
    }

    /// Writes the ledger unless it encodes as `last` did and the file is still there; what was last written.
    private nonisolated static func write(_ ledger: DownloadLedger, to file: URL, unless last: Data?) async -> Data? {
        let fileManager = FileManager.default
        guard let data = try? encoder.encode(ledger),
            data != last || !fileManager.fileExists(atPath: file.path(percentEncoded: false))
        else { return last }
        var directory = file.deletingLastPathComponent()
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
        guard (try? data.write(to: file, options: .atomic)) != nil else { return last }
        return data
    }

    /// What this device keeps for itself: the ledger and the kept answers, which hold enum values as
    /// the server sent them. Keys are sorted, as an unchanged ledger is told by its bytes.
    nonisolated static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        encoder.userInfo[.keepsUnknownValues] = true
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(ServerDates().encode(date))
        }
        return encoder
    }()

    nonisolated static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            try ServerDates().decode(decoder.singleValueContainer().decode(String.self))
        }
        return decoder
    }()
}
