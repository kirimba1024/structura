import AppKit

@MainActor final class CommandArtworkCredits: NSObject {
    static let shared = CommandArtworkCredits()

    @objc func show(_ sender: Any?) {
        let text =
            "Fugue Icons © 2011 Yusuke Kamiyamane · CC BY 3.0\n\nTwo status icons retain their original 16×16 grid. Display uses four transparency levels and nearest-neighbour scaling."
        let credits = NSMutableAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor])
        for (title, url) in [
            ("Fugue Icons", "https://p.yusukekamiyamane.com/"),
            ("CC BY 3.0", "https://creativecommons.org/licenses/by/3.0/"),
        ] {
            credits.addAttribute(.link, value: URL(string: url)!, range: (text as NSString).range(of: title))
        }
        NSApplication.shared.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}
