// swift run scan-file Examples/receipt.jpg [out.pdf]
import CameraScanner
import Foundation

let arguments = CommandLine.arguments.dropFirst()
guard let path = arguments.first else {
    print("usage: scan-file <picture> [out.pdf]")
    exit(2)
}

let frame = try Frame(contentsOf: URL(fileURLWithPath: path))
let recognizer = VisionRecognizer(languages: ["en-US", "es-ES"])
let page = try await DocumentScanner(recognizer: recognizer).scan(frame)

print("picture  \(Int(frame.size.width)) x \(Int(frame.size.height))")
print("page     \(page.image.width) x \(page.image.height)\(page.outline == nil ? ", no paper found" : ", straightened")")
for code in try await recognizer.barcodes(in: frame) { print("code     \(code.content)") }

let receipt = Receipt(page.lines, dateOrder: .dayFirst)
if let total = receipt.total {
    print("receipt  \(receipt.merchant ?? "?"), \(receipt.date.map { "\($0.year!)-\($0.month!)-\($0.day!)" } ?? "no date")")
    for item in receipt.items { print("         \(item.amount)  \(item.name)") }
    print("total    \(total), adds up: \(receipt.addsUp.map(String.init) ?? "unknown")")
} else {
    print(page.text)
}

if let output = arguments.dropFirst().first {
    try pdf(of: [page]).write(to: URL(fileURLWithPath: output))
    print("written  \(output)")
}
