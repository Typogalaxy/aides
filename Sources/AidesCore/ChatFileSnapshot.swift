import Foundation

public enum ChatFileSnapshot {
    public static func read(_ url: URL) throws -> ChatFileAttachment {
        let path = url.path
        let components = url.pathComponents
        let comparablePath = path.precomposedStringWithCanonicalMapping.lowercased()
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
            .precomposedStringWithCanonicalMapping.lowercased()
        let protectedRoots = [home + "/library/application support/aides", home + "/library/keychains"]
        guard url.isFileURL, path.hasPrefix("/"), path.utf8.count <= 4_096, components.count <= 64,
              comparablePath != home, !home.hasPrefix(comparablePath.hasSuffix("/") ? comparablePath : comparablePath + "/"),
              !components.contains(where: ChatAttachmentFiles.isProtectedComponent),
              !protectedRoots.contains(where: { comparablePath == $0 || comparablePath.hasPrefix($0 + "/") }),
              !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw ChatAttachmentError.invalid
        }
        let attributes = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey])
        guard attributes.isSymbolicLink != true, attributes.isAliasFile != true else { throw ChatAttachmentError.invalid }

        let name = url.lastPathComponent
        let attachment: ChatFileAttachment
        if attributes.isDirectory == true {
            let entries = try ChatAttachmentFiles.list(in: url)
            let limit = ChatFileAttachment.maximumFolderEntries
            attachment = ChatFileAttachment(name: name, entries: Array(entries.prefix(limit)), truncated: entries.count > limit)
        } else if attributes.isRegularFile == true {
            let isImage = ChatImageSnapshot.supports(url)
            let limit = isImage ? ChatImageSnapshot.maximumSourceBytes : ChatFileAttachment.maximumFileBytes
            let bytes: Data
            do {
                bytes = try ChatAttachmentFiles.read(name, in: url.deletingLastPathComponent(), maximumBytes: limit)
            } catch ChatAttachmentFileError.tooLarge {
                throw isImage ? ChatAttachmentError.image : ChatAttachmentError.text
            }
            if isImage {
                attachment = ChatFileAttachment(name: name, image: try ChatImageSnapshot.make(from: bytes))
            } else {
                guard let text = String(data: bytes, encoding: .utf8) else { throw ChatAttachmentError.text }
                attachment = ChatFileAttachment(name: name, text: text)
            }
        } else {
            throw ChatAttachmentError.invalid
        }
        try ChatFileAttachment.validate([attachment])
        return attachment
    }
}
