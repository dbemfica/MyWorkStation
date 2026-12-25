import Foundation

protocol GitDirectoryReading: Sendable {
    func children(of directory: String) throws -> [String]
    func hasRepositoryMarker(in directory: String) -> Bool
}

struct GitRepositoryDiscovery: Sendable {
    let filesystem: any GitDirectoryReading

    func candidates(in root: String, depth: Int = 2) throws -> [String] {
        var results: [String] = []
        var directories = [(root, 0)]
        var index = 0
        while index < directories.count, index < 128 {
            let (directory, level) = directories[index]
            index += 1
            if filesystem.hasRepositoryMarker(in: directory) {
                results.append(directory)
            } else if level < depth {
                let children = try filesystem.children(of: directory)
                directories.append(contentsOf: children.prefix(128 - directories.count).map { ($0, level + 1) })
            }
        }
        return results
    }
}

struct LocalGitDirectoryReader: GitDirectoryReading {
    func children(of directory: String) throws -> [String] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let entries = try FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: directory), includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        )
        return entries.compactMap { url -> String? in
            guard !["node_modules", "build", "vendor"].contains(url.lastPathComponent),
                  let properties = try? url.resourceValues(forKeys: keys),
                  properties.isDirectory == true, properties.isSymbolicLink != true else { return nil }
            return url.path
        }.sorted()
    }

    func hasRepositoryMarker(in directory: String) -> Bool {
        FileManager.default.fileExists(atPath: URL(fileURLWithPath: directory).appendingPathComponent(".git").path)
    }
}
