import Foundation
import XCTest

@testable import Assets

final class WikiSchemaTests: XCTestCase {
    func testTypedArticleRoundTripKeepsSlotsTagsUnitsAndVariantScope() throws {
        let manifest = try XCTUnwrap(WikiManifest.bundled(clientVersion: "1.21.1"))
        let value = try article()
        try value.validate(in: manifest)
        let reopened = try JSONDecoder().decode(WikiSchema.Article.self, from: JSONEncoder().encode(value))
        try reopened.validate(in: manifest)
        XCTAssertEqual(reopened.recipes.first?.slots.first?.alternatives.first?.kind, .tag)
        XCTAssertEqual(reopened.recipes.first?.slots.first?.alternatives.first?.resourceID, "minecraft:oak_logs")
        XCTAssertEqual(reopened.recipes.first?.result?.count, 4)
        XCTAssertEqual(reopened.keyFacts.first?.value.number, 1)
        XCTAssertEqual(reopened.keyFacts.first?.value.unit, "fixture units")
    }

    func testBrokenArticleReferencesAndMisleadingRecipesAreRejected() throws {
        let manifest = try XCTUnwrap(WikiManifest.bundled(clientVersion: "1.21.1"))
        let mutations: [(inout [String: Any]) -> Void] = [
            { $0["schemaVersion"] = 2 },
            { $0["appliesTo"] = ["edition": "java", "clientVersions": ["26.3"], "differences": []] },
            { $0["related"] = [["articleID": "example:missing", "reason": "Fixture"]] },
            { $0["keyFacts"] = [["id": "number", "title": "Fixture", "value": ["number": 1], "sourceRefs": [0]]] },
            {
                var recipes = $0["recipes"] as! [[String: Any]]
                recipes[0]["result"] = ["resourceID": "minecraft:oak_planks", "count": 64]
                $0["recipes"] = recipes
            },
            {
                var recipes = $0["recipes"] as! [[String: Any]]
                recipes[0]["slots"] = [["index": 0, "alternatives": []]]
                $0["recipes"] = recipes
            },
            {
                var variants = $0["variantFacts"] as! [[String: Any]]
                variants[0]["resource"] = ["resourceID": "minecraft:spruce_planks", "kind": "block"]
                $0["variantFacts"] = variants
            },
        ]
        for mutate in mutations { XCTAssertThrowsError(try article(mutate).validate(in: manifest)) }
    }

    func testRelatedResourcesCanShareAnArticleWithoutMergingTheirTypedTargets() throws {
        let manifest = try XCTUnwrap(WikiManifest.bundled(clientVersion: "1.21.1"))
        let links: [[String: Any]] = [("spruce_planks", "block"), ("birch_planks", "block"), ("spruce_planks", "item")].map { id, kind in
            ["articleID": "minecraft:topic/planks", "reason": "Another wood resource.", "resource": ["resourceID": "minecraft:" + id, "kind": kind]]
        }
        let value = try article { raw in
            var variants = raw["variantFacts"] as! [[String: Any]]
            variants[0]["related"] = links
            raw["variantFacts"] = variants
        }
        try value.validate(in: manifest)
        let related = try XCTUnwrap(value.variantFacts.first?.related)
        XCTAssertEqual(related.count, 3)
        XCTAssertEqual(Set(related.map(\.id)).count, 3)
        XCTAssertEqual(Set(related.map(\.articleID)), ["minecraft:topic/planks"])
    }

    func testRelatedRejectsUntypedSelfLinksCurrentResourcesDuplicatesAndBorrowedArticles() throws {
        let manifest = try XCTUnwrap(WikiManifest.bundled(clientVersion: "1.21.1"))
        let sibling: [String: Any] = [
            "articleID": "minecraft:topic/planks", "reason": "Another wood resource.",
            "resource": ["resourceID": "minecraft:spruce_planks", "kind": "block"],
        ]
        let invalid: [[[String: Any]]] = [
            [["articleID": "minecraft:topic/planks", "reason": "Untyped self link."]],
            [["articleID": "minecraft:topic/planks", "reason": "Current resource.", "resource": ["resourceID": "minecraft:oak_planks", "kind": "block"]]],
            [sibling, sibling.merging(["reason": "Same destination, different words."]) { _, new in new }],
            [["articleID": "minecraft:topic/planks", "reason": "Wrong article.", "resource": ["resourceID": "minecraft:stone", "kind": "block"]]],
        ]
        for links in invalid {
            XCTAssertThrowsError(
                try article { raw in
                    var variants = raw["variantFacts"] as! [[String: Any]]
                    variants[0]["related"] = links
                    raw["variantFacts"] = variants
                }.validate(in: manifest))
        }
    }

    func testSchemaValidationCannotSubstituteForIndependentEditorialAndVisualReview() throws {
        let manifest = try XCTUnwrap(WikiManifest.bundled(clientVersion: "1.21.1"))
        XCTAssertThrowsError(
            try article { raw in
                var review = raw["provenance"] as! [String: Any]
                review["editorialState"] = "accepted"
                raw["provenance"] = review
            }.validate(in: manifest))
        XCTAssertThrowsError(
            try article { raw in
                var review = raw["provenance"] as! [String: Any]
                review["editorialState"] = "accepted"
                review["reviewer"] = review["author"]
                review["visualState"] = "reviewed"
                review["visualEvidence"] = ["fixture.png"]
                raw["provenance"] = review
            }.validate(in: manifest))
        XCTAssertThrowsError(
            try article { raw in
                var review = raw["provenance"] as! [String: Any]
                review["editorialState"] = "accepted"
                review["reviewer"] = "Independent fixture reviewer"
                review["visualState"] = "reviewed"
                review["visualEvidence"] = ["fixture.png"]
                raw["provenance"] = review
            }.validate(in: manifest))
    }

    func testVariantCannotOverflowTheMainFactsEvenWhenBothListsFitSeparately() throws {
        let manifest = try XCTUnwrap(WikiManifest.bundled(clientVersion: "1.21.1"))
        let value = try article { raw in
            raw["keyFacts"] = (0..<6).map { ["id": "fact-\($0)", "title": "Fixture", "value": ["text": "Fixture"], "sourceRefs": [0]] as [String: Any] }
            var variants = raw["variantFacts"] as! [[String: Any]]
            variants[0]["facts"] = [["id": "extra", "title": "Extra", "value": ["text": "Fixture"], "sourceRefs": [0]]]
            raw["variantFacts"] = variants
        }
        XCTAssertThrowsError(try value.validate(in: manifest))
    }

    func testDynamicRecipeKeepsItsReasonWithoutAnInventedGridOrResult() throws {
        let value = try article {
            var variants = $0["variantFacts"] as! [[String: Any]]
            variants[0]["recipeRefs"] = [] as [String]
            $0["variantFacts"] = variants
            $0["recipes"] = [
                [
                    "recipeRef": "minecraft:decorated_pot", "state": "dynamic", "origin": "client",
                    "layout": "special", "slots": [], "blocker": "Computed from the decorated sherd inputs.",
                ]
            ]
        }
        try value.validate(in: XCTUnwrap(WikiManifest.bundled(clientVersion: "1.21.1")))
        XCTAssertNil(value.recipes.first?.result)
    }

    func testBlockedWorkNeedsAReasonAndIdentifiersKeepTheirNamespace() throws {
        let review = #"{"editorialState":"blocked","visualState":"unreviewed","sources":[]}"#
        XCTAssertThrowsError(try JSONDecoder().decode(WikiSchema.Review.self, from: Data(review.utf8)).validate())
        for id in ["minecraft:stone", "example:stone", "example:folder/stone"] { XCTAssertTrue(WikiSchema.identifier(id)) }
        for id in ["stone", ":stone", "minecraft:", "example:../stone", "example:/stone", "example:STONE"] { XCTAssertFalse(WikiSchema.identifier(id)) }
    }

    private func article(_ mutate: (inout [String: Any]) -> Void = { _ in }) throws -> WikiSchema.Article {
        let resource: [String: Any] = ["resourceID": "minecraft:oak_planks", "kind": "block"]
        var raw: [String: Any] = [
            "schemaVersion": 1,
            "identity": [
                "articleID": "minecraft:topic/planks", "name": "Schema fixture", "type": "Fixture",
                "resources": [resource], "familyID": "minecraft:planks",
            ],
            "appliesTo": ["edition": "java", "clientVersions": ["1.21.1"], "differences": []],
            "summary": "Test data for the article schema; this is not an editorial reference.",
            "preview": ["presentation": "model", "resource": resource],
            "keyFacts": [["id": "fixture", "title": "Fixture number", "value": ["number": 1, "unit": "fixture units"], "sourceRefs": [0]]],
            "obtaining": [["method": "Fixture", "summary": "Schema test data.", "recipeRefs": ["minecraft:oak_planks"], "sourceRefs": [0]]],
            "recipes": [
                [
                    "recipeRef": "minecraft:oak_planks", "state": "resolved", "origin": "client", "layout": "shapeless",
                    "slots": [["index": 0, "alternatives": [["kind": "tag", "resourceID": "minecraft:oak_logs", "count": 1]]]],
                    "result": ["resourceID": "minecraft:oak_planks", "count": 4],
                ]
            ],
            "variantFacts": [["resource": resource, "facts": [], "recipeRefs": ["minecraft:oak_planks"]]],
            "details": [["title": "Fixture details", "paragraphs": ["Schema test data."], "sourceRefs": [0]]],
            "related": [["articleID": "minecraft:topic/crafting", "reason": "Schema test link."]],
            "editorialVersion": "fixture-v1",
            "provenance": [
                "editorialState": "drafted", "visualState": "unreviewed", "batchID": "schema-fixture", "author": "Fixture author",
                "sources": [
                    [
                        "title": "Fixture source", "url": "https://example.invalid/fixture", "revision": "fixture-v1",
                        "readAt": "2026-10-30", "license": "Test data", "attribution": "Schema test fixture",
                    ]
                ],
            ],
        ]
        mutate(&raw)
        return try JSONDecoder().decode(WikiSchema.Article.self, from: JSONSerialization.data(withJSONObject: raw))
    }
}
