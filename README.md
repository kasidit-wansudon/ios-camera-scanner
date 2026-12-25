# ios-camera-scanner

Point a phone at a sheet of paper and get a straight, readable page: found, cut out, corrected and read on the
device. Also reads QR and bar codes, till receipts, and writes PDFs that can be searched. Built on Apple's Vision,
Core Image and AVFoundation, without other dependencies.

![A tilted receipt in bad light, and the page made from it](docs/before-after.jpg)

The picture on the left is drawn by the tests, not taken with a camera; see [Tests](#tests).

## Try it on a Mac

The camera needs a phone, everything behind it does not:

```bash
git clone https://github.com/kasidit-wansudon/ios-camera-scanner
cd ios-camera-scanner
swift run scan-file Examples/receipt.jpg receipt.pdf
```

```
picture  2100 x 2800
page     1557 x 2336, straightened
code     link(https://example.com/r/1042, host: "example.com")
receipt  Corner Market, 2026-12-24
         18.5  Coffee beans 1kg
         2.95  Oat milk
         4.2  Rye bread
         -1  Coupon
total    26.38, adds up: true
written  receipt.pdf
```

The first run can take a minute, because Vision prepares its text model for each new program.

## In an app

iOS 16 or macOS 13, Swift 6. Add the package by its URL and the branch `main` (there are no tagged versions) and put
`NSCameraUsageDescription` into the Info.plist.

```swift
import CameraScanner
import SwiftUI

struct ReceiptCamera: View {
    @State private var receipt: Receipt?

    var body: some View {
        ScannerView(LiveScanner([.documents, .codes])) { event in
            switch event {
            case .page(let page): receipt = Receipt(page.lines, dateOrder: .dayFirst)
            case .code(let code): if case .link(_, let host) = code.content { print("leads to", host) }
            case .outline: break
            }
        }
        .overlay(alignment: .bottom) { Text(receipt?.total?.formatted() ?? "Hold a receipt in view") }
    }
}
```

`ScannerView` is iOS only. It draws the outline of the paper and takes the page by itself once the paper has been
still for 0.8 seconds; the next page follows when the paper is moved or replaced. A code is reported once per visit,
after it was read the same way twice.

With a picture you already have, and with a place to keep the result:

```swift
let page = try await DocumentScanner().scan(Frame(picture))     // a CGImage, or Frame(contentsOf: file)

let history = try ScanHistory(folder: folder)
let id = try await history.add(page)
let file = try await history.export(id, as: .pdf)               // or .jpeg, .png
let coffee = try await history.entries(.document, matching: "coffee")
```

## How it works

- **The shape of the page.** A sheet seen at an angle looks too short, and stretching its corners into a rectangle
  keeps that mistake. `Quad.aspectRatio(in:)` works out the focal length from the four corners and from it the real
  proportions, so an A4 page comes out as A4, in the tests within 3 %.
- **Shadows.** Each part of the page is divided by the brightness of the paper around it. `DocumentScanner(look: .photo)`
  leaves the picture as it is.
- **Receipts.** `Receipt` finds items, tax, tip and total in English and Spanish and checks them against each other.
  `addsUp == false` means that something was misread: let a person look.
- **Codes from strangers.** Nothing is opened. A link comes with the host it really leads to, so
  `https://my-bank.com@evil.example` shows `evil.example`. Wi-Fi codes are taken apart, and article numbers need a
  correct check digit. Every other scheme, and an address that disguises its host, is plain text.
- **History.** One SQLite file and the pictures beside it, encrypted by iOS while the phone is locked. Deleting a scan
  deletes its picture and its exports.
- **Your own recognition.** Everything asks the protocol `Recognizer`; `VisionRecognizer` is the built-in one. The
  camera is a `FrameSource`, and `LiveScanner` runs with any stream of frames.

## Limits

- **Not yet run on a phone.** The iOS code (`ScannerView` and the camera settings) compiles for iOS devices, and
  nothing more is known about it. The tests run on macOS and never open a camera.
- Real photographs were not part of the tests either. Crumpled paper, white paper on a white table and handwriting
  are untested.
- A page that lies sideways or upside down is not turned upright.
- The real proportions are found in uncropped pictures only. When the phone is tilted in one direction only, the lens of a
  usual phone camera is assumed.
- Receipts: amounts need two decimals, dates need numbers (`24/12/2026`, not `24 Dec`), and both the digits 0 to 9. `VisionRecognizer` reads
  English unless you name other languages: `VisionRecognizer(languages: ["es-ES"])`.
- `ScannerView` is made for a phone held upright.

## Tests

```bash
swift test
```

The tests draw sheets, receipts and codes, photograph them with a computed pinhole camera on a dark, unevenly lit
table, and let Vision read the result. Because the camera is computed, the true corners and proportions are known.
The live scanner is tested with prepared answers and times: slow drifting, missed frames, a phone that takes seconds for a
page, a recognizer that fails, a reader that leaves. `DRAW_SAMPLE=1 swift test` draws `Examples/receipt.jpg` again.

MIT License
