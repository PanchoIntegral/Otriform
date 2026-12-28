import Foundation

struct SavedChat: Codable {
    let id: UUID
    let title: String
    let date: Date
    var messages: [ChatSession.Message]
    let answers: [UUID: ChatResponse]
}

/// Conversations on this Mac, one file each and a folder for its attachments. They hold what the user wrote, so only the user can read them.
struct ChatArchive {
    /// The start of a file, enough for a list.
    struct Entry: Codable, Identifiable, Equatable {
        let id: UUID
        let title: String
        let date: Date
    }

    var folder = URL.applicationSupportDirectory.appending(path: "Otriform/Chats")

    private func file(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".json") }

    /// Newest first. Files that cannot be read are left alone.
    /// shortcut: parses every file on the main thread, add an index if hundreds of chats make opening the panel slow.
    func entries() -> [Entry] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Entry.self, from: Data(contentsOf: $0)) }
            .sorted { $0.date > $1.date }
    }

    private func attachments(_ id: UUID) -> URL { folder.appending(path: id.uuidString) }

    /// An attachment whose file is gone comes back empty.
    func read(_ id: UUID) throws -> SavedChat {
        var chat = try JSONDecoder().decode(SavedChat.self, from: Data(contentsOf: file(id)))
        for index in chat.messages.indices {
            chat.messages[index].attachments = chat.messages[index].attachments?.map { attachment in
                var attachment = attachment
                attachment.data = (try? Data(contentsOf: attachments(id).appending(path: attachment.id.uuidString))) ?? Data()
                return attachment
            }
        }
        return chat
    }

    func write(_ chat: SavedChat) throws {
        let data = try JSONEncoder().encode(chat)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for attachment in chat.messages.flatMap({ $0.attachments ?? [] }) where !attachment.data.isEmpty {
            let folder = attachments(chat.id), file = folder.appending(path: attachment.id.uuidString)
            guard !FileManager.default.fileExists(atPath: file.path) else { continue }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try attachment.data.write(to: file, options: .atomic)
        }
        try data.write(to: file(chat.id), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file(chat.id).path)
    }

    func delete(_ id: UUID) throws {
        let folder = attachments(id)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        try FileManager.default.removeItem(at: file(id))
    }
}
