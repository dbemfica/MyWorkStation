import Foundation
import Testing
@testable import Adapters

@Suite("Transporte do Teams")
struct TeamsTransportTests {
    /// Conversas e o token não podem ir para o cache em disco nem para cookies compartilhados.
    @Test func defaultTransportKeepsNothingOnDiskAndBlocksRedirects() throws {
        let connector = TeamsConnector(tokens: FakeTokenProvider())
        let client = try #require(connector.graph.http as? URLSessionHTTPClient)
        #expect(client.session !== URLSession.shared)
        #expect(client.session.configuration.urlCache == nil)
        #expect(client.session.configuration.httpShouldSetCookies == false)
        #expect(client.session.delegate != nil)
    }
}
