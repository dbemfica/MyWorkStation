import Testing
@testable import Adapters

struct GitDiscoveryTests {
    @Test func findsRepositoryRootsAndStopsAtDepthLimit() throws {
        let filesystem = DiscoveryFilesystem(
            childrenByPath: [
                "/synthetic": ["/synthetic/front", "/synthetic/nested"],
                "/synthetic/nested": ["/synthetic/nested/api", "/synthetic/nested/deeper"],
                "/synthetic/nested/deeper": ["/synthetic/nested/deeper/internal"],
            ],
            markers: ["/synthetic/front", "/synthetic/nested/api", "/synthetic/nested/deeper/internal"]
        )
        let discovery = GitRepositoryDiscovery(filesystem: filesystem)
        #expect(try discovery.candidates(in: "/synthetic", depth: 2) == ["/synthetic/front", "/synthetic/nested/api"])
    }
}

private struct DiscoveryFilesystem: GitDirectoryReading {
    let childrenByPath: [String: [String]]
    let markers: Set<String>

    func children(of directory: String) throws -> [String] { childrenByPath[directory, default: []] }
    func hasRepositoryMarker(in directory: String) -> Bool { markers.contains(directory) }
}
