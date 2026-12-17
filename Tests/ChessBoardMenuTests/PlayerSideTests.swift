import Foundation
import XCTest
@testable import ChessBoardMenu

final class PlayerSideTests: XCTestCase {
    func testNewInstallationAndSavedChoices() throws {
        let suite = "local.chessboardmenu.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(PlayerSide.load(from: defaults), .automatic)
        for side in [PlayerSide.black, .white, .automatic] {
            side.save(to: defaults)
            let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
            XCTAssertEqual(PlayerSide.load(from: reopened), side)
        }
    }

    func testPreviousExplicitChoiceSurvivesUpgrade() throws {
        for black in [true, false] {
            let suite = "local.chessboardmenu.test." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(black, forKey: "blackAtBottom")
            XCTAssertEqual(PlayerSide.load(from: defaults), black ? .black : .white)
            PlayerSide.automatic.save(to: defaults)
            XCTAssertEqual(PlayerSide.load(from: defaults), .automatic)
        }
    }

    func testAutoResolvesAndConfirmsFlipBeforeChangingCoordinates() {
        var side = AutomaticBoardSide()
        XCTAssertNil(side.observe(nil))
        XCTAssertEqual(side.observe(false), false)
        XCTAssertEqual(side.observe(nil), false)
        XCTAssertNil(side.observe(true))
        XCTAssertNil(side.observe(nil))
        XCTAssertEqual(side.observe(false), false)
        XCTAssertNil(side.observe(true))
        XCTAssertEqual(side.observe(true), true)
    }
}
