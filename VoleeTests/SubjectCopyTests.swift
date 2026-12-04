//
//  SubjectCopyTests.swift
//  VoleeTests
//
//  The kid-setup copy helper (Kat 07/28, defect 06). The interesting case
//  is possessive: a parent setting up "Alexis" or "Chris" hits the
//  name-ends-in-s rule, and `.capitalized` would mangle it into "Alexis'S".
//

import XCTest
@testable import Volee

final class SubjectCopyTests: XCTestCase {

    // MARK: - Solo path keeps the second person

    func testNilNameStaysSecondPerson() {
        XCTAssertEqual(SubjectCopy.subject(nil), "you")
        XCTAssertEqual(SubjectCopy.possessive(nil), "your")
        XCTAssertFalse(SubjectCopy.isThirdPerson(nil))
    }

    /// A name that's present but blank is the same as absent. The family
    /// flow can hand over "" before the parent has typed anything.
    func testBlankNameStaysSecondPerson() {
        XCTAssertEqual(SubjectCopy.subject("   "), "you")
        XCTAssertEqual(SubjectCopy.possessive(""), "your")
        XCTAssertFalse(SubjectCopy.isThirdPerson("  "))
    }

    // MARK: - Family path switches to the name

    func testNamedSubjectUsesTheName() {
        XCTAssertEqual(SubjectCopy.subject("Alexis"), "Alexis")
        XCTAssertTrue(SubjectCopy.isThirdPerson("Alexis"))
    }

    func testSurroundingWhitespaceIsTrimmed() {
        XCTAssertEqual(SubjectCopy.subject("  Mille  "), "Mille")
        XCTAssertEqual(SubjectCopy.possessive(" Mille "), "Mille's")
    }

    // MARK: - Possessive

    func testPossessiveAddsApostropheS() {
        XCTAssertEqual(SubjectCopy.possessive("Mille"), "Mille's")
    }

    /// Chicago keeps the extra s on a name that already ends in one.
    /// Tennis rosters are full of these, so it's worth pinning.
    func testPossessiveOfNameEndingInSKeepsTheExtraS() {
        XCTAssertEqual(SubjectCopy.possessive("Alexis"), "Alexis's")
        XCTAssertEqual(SubjectCopy.possessive("Chris"), "Chris's")
    }

    // MARK: - Sentence-start capitalisation

    /// `.capitalized` would return "Alexis'S" here — the whole reason
    /// `capitalizedFirst` exists.
    func testCapitalizedFirstLeavesTheRestAlone() {
        XCTAssertEqual(SubjectCopy.possessive("Alexis").capitalizedFirst, "Alexis's")
        XCTAssertEqual(SubjectCopy.possessive(nil).capitalizedFirst, "Your")
    }

    func testCapitalizedFirstOnEmptyStringDoesNotCrash() {
        XCTAssertEqual("".capitalizedFirst, "")
    }
}
