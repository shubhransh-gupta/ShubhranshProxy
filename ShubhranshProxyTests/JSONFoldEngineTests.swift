//
//  JSONFoldEngineTests.swift
//  ShubhranshProxyTests
//

import Foundation
import Testing
@testable import ShubhranshProxy

struct JSONFoldEngineTests {
    @Test func parsesBracketsAndIgnoresBracketsInsideStrings() {
        let json = """
        {
          "note": "hello {world} [1, 2]",
          "items": [
            1,
            2
          ]
        }
        """
        let doc = ParsedFoldDocument(source: json)
        #expect(doc.pairs.count == 2)
        #expect(doc.foldablePairs.count == 2)

        let root = doc.pairs[0]
        #expect(root.kind == .brace)
        #expect(root.openLine == 0)
        #expect(root.closeLine == 6)

        let items = doc.pairs[1]
        #expect(items.kind == .bracket)
        #expect(items.openLine == 2)
        #expect(items.closeLine == 5)

        // Clicking on opening brace or closing brace finds the same root pair
        #expect(doc.pair(atSourceOffset: root.openOffset)?.id == root.id)
        #expect(doc.pair(atSourceOffset: root.closeOffset)?.id == root.id)
        #expect(doc.pair(atSourceOffset: root.closeOffset + 1)?.id == root.id)
    }

    @Test func foldsNestedBlocksIntoInlinePlaceholdersAndUnfoldsCleanly() {
        let json = """
        {
          "user": {
            "id": 42,
            "roles": [
              "admin",
              "dev"
            ]
          },
          "ok": true
        }
        """
        let doc = ParsedFoldDocument(source: json)
        let userPair = doc.foldablePairs.first { $0.openLine == 1 }!
        let rolesPair = doc.foldablePairs.first { $0.openLine == 3 }!

        // Fold inner roles array only
        let renderedInner = RenderedFoldDocument(document: doc, foldedPairIDs: [rolesPair.id])
        #expect(renderedInner.displayText.contains("\"roles\": [ … ]"))
        #expect(renderedInner.foldedPills.count == 1)
        #expect(renderedInner.foldedPills[0].pairID == rolesPair.id)

        // Fold outer user object -> inner roles pill is subsumed cleanly
        let renderedOuter = RenderedFoldDocument(document: doc, foldedPairIDs: [userPair.id, rolesPair.id])
        #expect(renderedOuter.displayText.contains("\"user\": { … },"))
        #expect(!renderedOuter.displayText.contains("\"roles\""))
        #expect(renderedOuter.foldedPills.count == 1)
        #expect(renderedOuter.foldedPills[0].pairID == userPair.id)
        #expect(renderedOuter.displayText.contains("\"ok\": true"))
    }

    @Test func findsEnclosingFoldablePairIDsForSearchAutoUnfold() {
        let json = """
        {
          "data": {
            "token": "secret_needle_123"
          }
        }
        """
        let doc = ParsedFoldDocument(source: json)
        let ns = json as NSString
        let needleLoc = ns.range(of: "secret_needle_123").location
        let enclosing = doc.foldablePairIDs(containingSourceOffset: needleLoc)
        #expect(enclosing.count == 2)
    }
}
