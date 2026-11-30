import AppKit
import XCTest

@testable import Shell

@MainActor final class MainMenuTests: XCTestCase {
    func testMenusReleaseTheirSessionsAfterRebuildingEverySection() throws {
        for _ in 0..<3 {
            weak var releasedMenu: ApplicationMenu?
            weak var releasedSession: DocumentSession?
            try autoreleasepool {
                let session = DocumentSession(options: try LaunchOptions([]))
                let menus = ApplicationMenu(session: session)
                releasedSession = session
                releasedMenu = menus
                for item in menus.root.items {
                    if let menu = item.submenu { menus.refresh(menu) }
                }
            }
            XCTAssertNil(releasedMenu)
            XCTAssertNil(releasedSession)
        }
    }
}
