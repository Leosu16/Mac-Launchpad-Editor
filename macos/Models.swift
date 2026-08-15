import CoreTransferable
import Foundation
import UniformTypeIdentifiers

struct LaunchpadLayout: Codable {
    var rows: Int
    var columns: Int
    var iconScale: Double
    var paddingScale: Double
    var pages: [[LayoutNode]]
    var source: String?
    var databasePath: String?
    var databaseAppCount: Int?
    var integrity: String?
    var warnings: [String]?
}

struct AppNode: Codable, Hashable, Identifiable {
    var kind = "app"
    var bundleID: String
    var title: String
    var version: String?
    var id: String { bundleID }
    enum CodingKeys: String, CodingKey { case kind, bundleID, title, version }
}

struct FolderNode: Codable, Hashable, Identifiable {
    var name: String
    var pages: [[AppNode]]
    var localID = UUID()
    var id: UUID { localID }
    var apps: [AppNode] { pages.flatMap { $0 } }
    enum CodingKeys: String, CodingKey { case kind, name, pages }

    init(name: String, pages: [[AppNode]]) {
        self.name = name
        self.pages = pages
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        pages = try container.decode([[AppNode]].self, forKey: .pages)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("folder", forKey: .kind)
        try container.encode(name, forKey: .name)
        try container.encode(pages, forKey: .pages)
    }
}

enum LayoutNode: Codable, Hashable, Identifiable {
    case app(AppNode)
    case folder(FolderNode)

    var id: String {
        switch self {
        case .app(let app): return "app:\(app.bundleID)"
        case .folder(let folder): return "folder:\(folder.id.uuidString)"
        }
    }

    var title: String {
        switch self {
        case .app(let app): return app.title
        case .folder(let folder): return folder.name
        }
    }

    var apps: [AppNode] {
        switch self {
        case .app(let app): return [app]
        case .folder(let folder): return folder.apps
        }
    }

    private enum CodingKeys: String, CodingKey { case kind }
    private enum Kind: String, Codable { case app, folder }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .app: self = .app(try AppNode(from: decoder))
        case .folder: self = .folder(try FolderNode(from: decoder))
        }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .app(let app): try app.encode(to: encoder)
        case .folder(let folder): try folder.encode(to: encoder)
        }
    }
}

struct CatalogApp: Codable, Hashable, Identifiable {
    var bundleID: String
    var title: String
    var version: String
    var path: String
    var nested: Bool
    var component: Bool
    var background: Bool
    var sourceKey: String
    var source: String
    var id: String { bundleID }
}

struct BackupRecord: Codable, Identifiable, Hashable {
    var name: String
    var createdAt: String
    var reason: String
    var size: Int64
    var id: String { name }
}

struct CatalogResponse: Codable { var apps: [CatalogApp] }
struct BackupsResponse: Codable { var backups: [BackupRecord] }
struct MutationResponse: Codable {
    var ok: Bool?
    var warnings: [String]?
    var layout: LaunchpadLayout?
    var backup: String?
    var path: String?
    var title: String?
}
struct APIErrorResponse: Codable { var error: String? }

extension UTType {
    static let launchpadLayoutNode = UTType(exportedAs: "com.leosu.maclaunchpadeditor.layout-node")
    static let launchpadPage = UTType(exportedAs: "com.leosu.maclaunchpadeditor.page")
}

struct LayoutDragItem: Codable, Equatable, Transferable {
    var page: Int
    var index: Int
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .launchpadLayoutNode)
    }
}

struct PageDragItem: Codable, Equatable, Transferable {
    var index: Int
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .launchpadPage)
    }
}

enum NodeDropMode: Equatable {
    case insertBefore
    case insertAfter
    case combine
}

struct NodeDropPreview: Equatable {
    var page: Int
    var index: Int
    var mode: NodeDropMode
}

enum CatalogFilter: String, CaseIterable, Identifiable {
    case notAdded, added, missing, all
    var id: String { rawValue }
}

struct FolderSelection: Identifiable, Equatable {
    var page: Int
    var index: Int
    var id: String { "\(page)-\(index)" }
}

struct FolderDragSource: Equatable {
    var selection: FolderSelection
    var index: Int
}

enum RestoreMode: String { case write, replace }
struct RestoreRequest: Identifiable {
    var backup: BackupRecord
    var mode: RestoreMode
    var id: String { "\(backup.name)-\(mode.rawValue)" }
}

struct RenameBackupRequest: Identifiable {
    var backup: BackupRecord
    var id: String { backup.name }
}
