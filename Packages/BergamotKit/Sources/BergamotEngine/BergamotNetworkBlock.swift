import Foundation
import CryptoKit
#if canImport(WebKit)
import WebKit

/// A content rule list that blocks every load except the `bergamot-asset` scheme, so the
/// engine page can never reach the network (seam 5). Spike S4: it also blocks `blob:`
/// workers, costs under 5 ms to compile, and leaves the custom scheme working.
enum BergamotNetworkBlock {
    /// Named after the rules' own hash: WebKit keeps compiled lists across launches, so a changed
    /// rule set must get a new name or installed copies would keep the old rules.
    static var identifier: String {
        let digest = SHA256.hash(data: Data(json.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return "app.simplewrite.bergamot.block-all-but-assets.\(digest)"
    }
    static let json = """
    [
      {"trigger": {"url-filter": ".*"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^\(BergamotAssetSchemeHandler.scheme)://.*"}, "action": {"type": "ignore-previous-rules"}}
    ]
    """

    @MainActor
    static func ruleList() async throws -> WKContentRuleList {
        guard let store = WKContentRuleListStore.default() else { throw BergamotError.engineUnavailable }
        if let existing = try? await store.contentRuleList(forIdentifier: identifier) { return existing }
        guard let list = try await store.compileContentRuleList(
            forIdentifier: identifier, encodedContentRuleList: json
        ) else { throw BergamotError.engineUnavailable }
        return list
    }
}
#endif
