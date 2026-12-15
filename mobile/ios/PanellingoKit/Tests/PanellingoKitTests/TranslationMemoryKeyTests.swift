import XCTest
@testable import PanellingoKit

final class TranslationMemoryKeyTests: XCTestCase {
    private func key(_ text: String, file: StaticString = #filePath, line: UInt = #line) throws -> TranslationMemoryKey {
        try XCTUnwrap(TranslationMemoryKey(text: text), "expected a key for \(text)", file: file, line: line)
    }

    func testNormalisationMatchesTheServerNFKCLowercaseTrim() {
        // Full-width Latin folds to ASCII.
        XCTAssertEqual(SourceNormalizer.normalize("ＨＥＬＬＯ"), "hello")
        // Half-width katakana folds to full-width katakana, not to hiragana.
        XCTAssertEqual(SourceNormalizer.normalize("  ｺﾝﾆﾁﾊ  "), "コンニチハ")
        // The ideographic space becomes a space under NFKC, then is trimmed.
        XCTAssertEqual(SourceNormalizer.normalize("\u{3000}世界\u{3000}"), "世界")
        XCTAssertEqual(SourceNormalizer.normalize("Mixed CASE Text"), "mixed case text")
        XCTAssertEqual(SourceNormalizer.normalize("ĐÙNG!!"), "đùng!!")
    }

    func testNormalisationKeepsInnerWhitespaceAndNewlines() {
        XCTAssertEqual(SourceNormalizer.normalize("a  b\nc"), "a  b\nc")
    }

    func testKeyFailsOnTextThatNormalisesToNothing() {
        XCTAssertNil(TranslationMemoryKey(text: ""))
        XCTAssertNil(TranslationMemoryKey(text: "   \n\t "))
        XCTAssertNil(TranslationMemoryKey(rawValue: "\u{3000}"))
    }

    func testKeysOfDifferentSpellingsOfTheSameLineAreEqual() throws {
        let first = try key("  ＨＥＬＬＯ  ")
        let second = try key("hello")
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.value, "hello")
    }

    func testKeyIsHashableAndUsableAsADictionaryKey() throws {
        var memories: [TranslationMemoryKey: String] = [:]
        memories[try key("世界")] = "thế giới"
        XCTAssertEqual(memories[try key("  世界  ")], "thế giới")
        XCTAssertEqual(memories.count, 1)
    }

    func testKeyRoundTripsThroughJSONAsAPlainString() throws {
        let original = try key("Hello")
        let data = try JSONEncoder().encode(original)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "\"hello\"")
        XCTAssertEqual(try JSONDecoder().decode(TranslationMemoryKey.self, from: data), original)
    }

    func testDecodingAnEmptyKeyThrows() {
        XCTAssertThrowsError(try JSONDecoder().decode(TranslationMemoryKey.self, from: Data("\"  \"".utf8)))
    }

    func testSHA256MatchesTheServerDigest() {
        // FIPS-180 test vector for "abc".
        XCTAssertEqual(
            ContentHasher.sha256Hex("abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
        XCTAssertEqual(
            ContentHasher.sha256Hex(""),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        XCTAssertEqual(ContentHasher.sha256Hex(Data("abc".utf8)), ContentHasher.sha256Hex("abc"))
        XCTAssertEqual(ContentHasher.sha256Hex("abc").count, 64)
    }
}
