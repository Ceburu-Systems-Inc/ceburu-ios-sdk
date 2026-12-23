import XCTest
@testable import CeburuAnalyticsSDK

final class PIIRedactionTests: XCTestCase {

    // MARK: - Drop rules

    func testPasswordDropped() {
        XCTAssertNil(Security.redact(["user.password": "hunter2"])["user.password"])
    }

    func testAuthorizationDropped() {
        XCTAssertNil(Security.redact(["Authorization": "Bearer tok"])["Authorization"])
    }

    func testCookieDropped() {
        XCTAssertNil(Security.redact(["session.cookie": "abc123"])["session.cookie"])
    }

    func testSecretDropped() {
        XCTAssertNil(Security.redact(["client.secret": "s3cr3t"])["client.secret"])
    }

    // MARK: - Redact rules

    func testTokenRedacted() {
        XCTAssertEqual(Security.redact(["auth.token": "jwt.xyz"])["auth.token"], "[REDACTED]")
    }

    func testCardRedacted() {
        XCTAssertEqual(Security.redact(["card.number": "4111111111111111"])["card.number"], "[REDACTED]")
    }

    // MARK: - Masked keys

    func testEmailAndPhoneMasked() {
        XCTAssertEqual(Security.redact(["user.email": "alice@example.com"])["user.email"], "[REDACTED]")
        XCTAssertEqual(Security.redact(["contact.phone": "+15555550100"])["contact.phone"], "[REDACTED]")
    }

    // MARK: - Free text

    func testFreeTextSecretsRedacted() {
        let out = Security.redactText("jo@example.com Bearer abc.def 4111 1111 1111 1111 api_key=s3cr3t")
        for leaked in ["jo@example.com", "abc.def", "4111", "s3cr3t"] { XCTAssertFalse(out.contains(leaked), leaked) }
        XCTAssertTrue(out.contains("api_key=[REDACTED]"))
    }

    func testIdsKept() {
        XCTAssertEqual(Security.redactText("4bf92f3577b34da6a3ce929d0e0e4736"), "4bf92f3577b34da6a3ce929d0e0e4736")
    }

    // MARK: - Passthrough

    func testNormalKeyPassthrough() {
        XCTAssertEqual(Security.redact(["screen": "checkout"])["screen"], "checkout")
    }

    func testUserNamePassthrough() {
        XCTAssertEqual(Security.redact(["user.name": "Alice"])["user.name"], "Alice")
    }

    // MARK: - Case-insensitivity

    func testPasswordKeyIsCaseInsensitive() {
        XCTAssertNil(Security.redact(["User.PASSWORD": "x"])["User.PASSWORD"])
    }

    func testTokenKeyIsCaseInsensitive() {
        XCTAssertEqual(Security.redact(["Auth.TOKEN": "y"])["Auth.TOKEN"], "[REDACTED]")
    }

    func testEmailKeyIsCaseInsensitive() {
        XCTAssertEqual(Security.redact(["User.Email": "bob@test.com"])["User.Email"], "[REDACTED]")
    }

    // MARK: - Empty input

    func testEmptyInputProducesEmptyOutput() {
        XCTAssertTrue(Security.redact([:]).isEmpty)
    }

    // MARK: - Multiple keys in one call

    func testMixedKeys() {
        let input: [String: String] = [
            "screen":       "checkout",
            "user.email":   "a@b.com",
            "user.token":   "tok",
            "user.password":"pw",
            "amount":       "99"
        ]
        let out = Security.redact(input)
        XCTAssertEqual(out["screen"], "checkout")
        XCTAssertEqual(out["amount"], "99")
        XCTAssertEqual(out["user.token"], "[REDACTED]")
        XCTAssertNil(out["user.password"])
        XCTAssertEqual(out["user.email"], "[REDACTED]")
        // Exactly 4 keys survive (password dropped)
        XCTAssertEqual(out.count, 4)
    }

    func testBoundedScalarsAreKept() {
        let out = Security.bound(["obj": Date(), "n": 3, "s": String(repeating: "x", count: 10_000),
                                  "exception.stacktrace": String(repeating: "y", count: 20_000), "ok": true])
        XCTAssertNil(out["obj"])
        XCTAssertEqual(out["n"], "3"); XCTAssertEqual(out["ok"], "true")
        XCTAssertEqual(out["s"]?.count, 4_096)
        XCTAssertEqual(out["exception.stacktrace"]?.count, 16_000)
        XCTAssertEqual(Security.bound(Dictionary(uniqueKeysWithValues: (1...200).map { ("k\($0)", $0) })).count, Security.maxAttributes)
        XCTAssertNil(Security.redact(["db_credentials": "x"])["db_credentials"])
        XCTAssertEqual(Security.redact(["api_key": "k"])["api_key"], "[REDACTED]")
    }

    func testNestedDictionariesAreFlattenedToDottedKeys() throws {
        let json = try JSONSerialization.jsonObject(with: Data(#"{"id":"V12","legs":3,"ratio":2.5,"live":true,"port":{"code":"MIA"}}"#.utf8))
        let ship: [String: Any] = ["name": "MG", "deck": 7]
        let out = Security.bound(["labels": ["index": "1", "ship": ship] as [String: Any],
                                  "labels.flat": "already dotted", "voyage": json])
        XCTAssertEqual(out, ["labels.index": "1", "labels.ship.name": "MG", "labels.ship.deck": "7",
                             "labels.flat": "already dotted", "voyage.id": "V12", "voyage.legs": "3",
                             "voyage.ratio": "2.5", "voyage.live": "true", "voyage.port.code": "MIA"])
    }

    func testNestingIsDepthLimited() {
        let level4: [String: Any] = ["e": "kept", "f": ["g": "dropped"]]
        let deep: [String: Any] = ["a": ["b": ["c": ["d": level4]]]]
        XCTAssertEqual(Security.bound(deep), ["a.b.c.d.e": "kept"])
    }

    func testArraysOfScalarsBecomeText() {
        let out = Security.bound(["tags": ["a", "b\"c"], "ids": [1, 2], "flags": [true, 2.5] as [Any], "mixed": [["x": 1]]])
        XCTAssertEqual(out["tags"], #"["a","b\"c"]"#)
        XCTAssertEqual(out["ids"], "[1,2]")
        XCTAssertEqual(out["flags"], "[true,2.5]")
        XCTAssertNil(out["mixed"])
    }

    func testFlattenedKeysStillRedactAndCountTowardsTheCap() {
        let out = Security.redact(Security.bound(["auth": ["password": "p", "token": "t"], "user": ["id": "u1"]]))
        XCTAssertEqual(out, ["auth.token": "[REDACTED]", "user.id": "u1"])
        let big = Dictionary(uniqueKeysWithValues: (1...200).map { ("k\($0)", $0) })
        XCTAssertEqual(Security.bound(["big": big, "after": 1]).count, Security.maxAttributes)
    }

    // MARK: - Document logs

    func testDocumentsStayNestedAndTyped() throws {
        let json = try JSONSerialization.jsonObject(with: Data(#"{"item_count":39,"ok":true,"ratio":2.5,"tags":["a","b"],"a":{"b":{"c":{"d":1}}}}"#.utf8))
        let out = Security.boundDocument([
            "log": ["level": "info"], "event.duration": 3_120_000_000,
            "shop": json, "mixed": [["x": 1]],
        ])
        XCTAssertEqual(out["log"], .object(["level": .string("info")]))
        XCTAssertEqual(out["event.duration"], .int(3_120_000_000))
        guard case .object(let shop)? = out["shop"] else { return XCTFail("shop") }
        XCTAssertEqual(shop["item_count"], .int(39))
        XCTAssertEqual(shop["ok"], .bool(true))
        XCTAssertEqual(shop["ratio"], .double(2.5))
        XCTAssertEqual(shop["tags"], .list([.string("a"), .string("b")]))
        XCTAssertNil(shop["a"])  // five levels: past the bound
        XCTAssertNil(out["mixed"])
    }

    func testDocumentsAreCapped() {
        let out = Security.boundDocument(["big": Dictionary(uniqueKeysWithValues: (1...200).map { ("k\($0)", $0) })])
        guard case .object(let big)? = out["big"] else { return XCTFail("big") }
        XCTAssertEqual(big.count, Security.maxDocumentFields)
    }

    func testDocumentsRedactAtEveryLevel() {
        let out = Security.redactDocument(Security.boundDocument([
            "user": ["password": "p", "auth_token": "t", "note": "mail jo@example.com"],
            "tags": ["jo@example.com", 1],
        ]))
        XCTAssertEqual(out["user"], .object(["auth_token": .string("[REDACTED]"), "note": .string("mail [REDACTED]")]))
        XCTAssertEqual(out["tags"], .list([.string("[REDACTED]"), .int(1)]))
    }

    func testDocumentFieldsAreFoundDottedOrNested() {
        let doc: [String: DocumentValue] = ["log": .object(["level": .string("warn")]), "trace.id": .string("t")]
        XCTAssertEqual(CeburuAnalyticsSDK.field(doc, "log.level"), .string("warn"))
        XCTAssertEqual(CeburuAnalyticsSDK.field(doc, "trace.id"), .string("t"))
        XCTAssertNil(CeburuAnalyticsSDK.field(doc, "span.id"))
    }

    func testQueuedDocumentsKeepTheirShapeAndOldEventsDecode() throws {
        let document: [String: DocumentValue] = ["shop": .object(["item_count": .int(39), "tags": .list([.string("a")]), "ratio": .double(2.5)])]
        let event = CeburuAnalyticsSDK.Event(eventId: "e", timestampUnixMs: 1, severity: .info, type: "log", message: "m",
                                             sessionId: "s", attributes: [:], traceId: nil, spanId: nil, document: document)
        let back = try JSONDecoder().decode(CeburuAnalyticsSDK.Event.self, from: JSONEncoder().encode(event))
        XCTAssertEqual(back.document, document)
        let old = #"{"eventId":"e","timestampUnixMs":1,"severity":2,"type":"log","message":"m","sessionId":"s","attributes":{}}"#
        XCTAssertNil(try JSONDecoder().decode(CeburuAnalyticsSDK.Event.self, from: Data(old.utf8)).document)
    }

    func testDocumentsBecomeAnOTLPMapBody() throws {
        let body = DocumentValue.object(["n": .int(39), "tags": .list([.bool(true)])]).otlp
        let values = try XCTUnwrap((body["kvlistValue"] as? [String: Any])?["values"] as? [[String: Any]])
        let n = try XCTUnwrap(values.first { $0["key"] as? String == "n" }?["value"] as? [String: Any])
        XCTAssertEqual(n["intValue"] as? String, "39")
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: body))
    }
}

