//  ProfileStore.swift  (Mac)
//
//  Loads/saves the per-app button profiles. On first launch it seeds from
//  the bundled DefaultProfiles.json; after that the user's edited copy in
//  Application Support wins. The Mac is the source of truth and ships the
//  whole ProfileSet to the iPad on connect (see AppModel.syncProfiles).

import Foundation

public final class ProfileStore {
    public private(set) var profiles: ProfileSet
    public var onChange: ((ProfileSet) -> Void)?

    private let fileURL: URL

    public init() {
        let support = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VetraProcesses", isDirectory: true)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        fileURL = support.appendingPathComponent("profiles.json")

        if let loaded = Self.loadFromDisk(fileURL) {
            profiles = loaded
        } else if let seeded = Self.loadBundledDefaults() {
            profiles = seeded
            Self.saveToDisk(seeded, fileURL)   // materialize so the user can edit it
        } else {
            profiles = ProfileSet()
        }
    }

    // MARK: Mutation

    public func update(_ newProfiles: ProfileSet) {
        profiles = newProfiles
        Self.saveToDisk(newProfiles, fileURL)
        onChange?(newProfiles)
    }

    public func button(id: UInt16, bundleId: String?) -> BarButton? {
        let profile = profiles.profile(for: bundleId)
        return (profile.topBar + profile.bottomBar).first { $0.id == id }
    }

    /// Reveal profiles.json in Finder so the user can hand-edit it.
    public var storeURL: URL { fileURL }

    // MARK: Disk

    private static func loadFromDisk(_ url: URL) -> ProfileSet? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ProfileSet.self, from: data)
    }

    private static func saveToDisk(_ profiles: ProfileSet, _ url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(profiles) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private static func loadBundledDefaults() -> ProfileSet? {
        guard let url = Bundle.main.url(forResource: "DefaultProfiles", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ProfileSet.self, from: data)
    }
}
