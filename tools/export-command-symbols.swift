import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 3 else {
    throw CocoaError(
        .fileReadNoSuchFile,
        userInfo: [
            NSLocalizedDescriptionKey:
                "Usage: swift export-command-symbols.swift <SVG directory> <PDF directory>"
        ])
}
let sources = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let destination = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let files = try FileManager.default.contentsOfDirectory(
    at: sources, includingPropertiesForKeys: nil
)
.filter { $0.pathExtension == "svg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
guard !files.isEmpty else {
    throw CocoaError(.fileReadNoSuchFile, userInfo: [NSURLErrorKey: sources])
}
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

for file in files {
    guard let image = NSImage(contentsOf: file), image.size == NSSize(width: 24, height: 24) else {
        throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: file])
    }
    let output = destination.appendingPathComponent(
        file.deletingPathExtension().lastPathComponent + ".pdf")
    let data = NSMutableData()
    var area = CGRect(origin: .zero, size: image.size)
    guard let consumer = CGDataConsumer(data: data as CFMutableData),
        let pdf = CGContext(consumer: consumer, mediaBox: &area, nil)
    else {
        throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: output])
    }
    image.cacheMode = .never
    pdf.beginPDFPage(nil)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: pdf, flipped: false)
    image.draw(in: area)
    NSGraphicsContext.restoreGraphicsState()
    pdf.endPDFPage()
    pdf.closePDF()
    try (data as Data).write(to: output, options: .atomic)
}
print("Exported \(files.count) 24 pt vector templates.")
