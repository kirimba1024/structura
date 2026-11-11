import AppKit

@MainActor final class CommandArtworkCredits: NSObject {
    static let shared = CommandArtworkCredits()

    @objc func show(_ sender: Any?) {
        let text =
            "Menu Icons by Vellidragon (Tammy Spahn) · CC0\nFugue Icons © 2011 Yusuke Kamiyamane · CC BY 3.0\n\nMenu Icons use transparency instead of the source colour key. Ready 16×16 tiles keep their original grid; composed icons use a 16×16 grid. Display uses four transparency levels and nearest-neighbour scaling."
        let credits = NSMutableAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor])
        for (title, url) in [
            ("Menu Icons", "https://opengameart.org/content/menu-icons-0"),
            ("CC0", "https://creativecommons.org/publicdomain/zero/1.0/"),
            ("Fugue Icons", "https://p.yusukekamiyamane.com/"),
            ("CC BY 3.0", "https://creativecommons.org/licenses/by/3.0/"),
        ] {
            credits.addAttribute(.link, value: URL(string: url)!, range: (text as NSString).range(of: title))
        }
        NSApplication.shared.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}
