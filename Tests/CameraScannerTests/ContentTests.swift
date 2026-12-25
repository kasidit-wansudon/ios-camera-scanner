import Foundation
import Testing
import Vision
@testable import CameraScanner

@Suite struct BarcodeContentTests {
    func content(_ text: String, _ symbology: VNBarcodeSymbology = .qr) -> Barcode.Content { Barcode(text, symbology: symbology).content }

    @Test func showsWhereALinkReallyLeads() throws {
        func host(_ text: String) -> String? { if case .link(_, let host) = content(text) { host } else { nil } }
        #expect(host("https://example.com/a?b=1") == "example.com")
        #expect(host("HTTPS://EXAMPLE.com")?.lowercased() == "example.com")
        #expect(host("https://my-bank.com@evil.example/login") == "evil.example")
        #expect(host("https://my-bank.com%2F@evil.example") == "evil.example")
        #expect(host("https://\u{0430}pple.com") == "xn--pple-43d.com")   // the first letter is Cyrillic
        #expect(host("https://[::1]/") == "::1")
    }

    /// Written in full these read `аpple.com` with a Cyrillic letter, `my-bank.com/.evil.example`, and a change of direction.
    @Test(arguments: ["https://%D0%B0pple.com", "https://my-bank.com%2F.evil.example", "https://my-bank.com%E2%80%AE.evil.example"])
    func aHostInDisguiseIsNoLink(text: String) {
        #expect(content(text) == .text(text))
    }

    @Test(arguments: ["javascript:alert(1)", "file:///etc/passwd", "tel:+15550100", "myapp://pay?to=x", "https://", "see https://example.com", "example.com"])
    func everythingElseIsText(text: String) {
        #expect(content(text) == .text(text))
    }

    @Test func readsWifi() {
        #expect(content("WIFI:T:WPA;S:Cafe;P:latte;;") == .wifi(network: "Cafe", password: "latte", hidden: false))
        #expect(content(#"WIFI:S:a\;b\:c;H:true;T:WPA;P:p\\w\"\,x;;"#) == .wifi(network: "a;b:c", password: #"p\w",x"#, hidden: true))
        #expect(content("WIFI:P:12:34;S:Cafe;;") == .wifi(network: "Cafe", password: "12:34", hidden: false))
        #expect(content("WIFI:T:nopass;S:Free;P:ignored;;") == .wifi(network: "Free", password: nil, hidden: false))
        #expect(content("WIFI:T:WPA;S:Free;P:;;") == .wifi(network: "Free", password: nil, hidden: false))
        #expect(content("WIFI:T:WPA;S:Cafe;P:latte") == .wifi(network: "Cafe", password: "latte", hidden: false))   // no end
        #expect(content("WIFI:T:WPA;P:x;;") == .text("WIFI:T:WPA;P:x;;"))
    }

    @Test func checksArticleNumbers() {
        #expect(content("4006381333931", .ean13) == .product(gtin: "04006381333931"))
        #expect(content("4006381333932", .ean13) == .text("4006381333932"))
        #expect(content("96385074", .ean8) == .product(gtin: "00000096385074"))
        #expect(content("4006381333931") == .text("4006381333931"))   // a QR code with digits is not an article
        // The same article as UPC-E and in full, one for each way zeros are left out.
        for (short, full) in [("04252614", "042100005264"), ("01234531", "012300000451"), ("01234543", "012340000053"), ("01234558", "012345000058")] {
            #expect(content(short, .upce) == content(full, .ean13), "\(short)")
            #expect(content(short, .upce) == .product(gtin: "00" + full))
        }
    }
}

@Suite struct ReceiptTests {
    /// Each row as Vision gives it: one line on the left, one on the right, slightly out of level, in no order,
    /// and set as close as receipts are.
    func read(_ rows: [(String, String)], order: Receipt.DateOrder = .dayFirst) -> Receipt {
        var lines: [TextLine] = []
        for (index, row) in rows.enumerated() {
            let y = 0.05 + Double(index) * 0.04
            lines.append(TextLine(row.0, box: CGRect(x: 0.1, y: y, width: 0.4, height: 0.038)))
            if !row.1.isEmpty { lines.append(TextLine(row.1, box: CGRect(x: 0.7, y: y + 0.008, width: 0.2, height: 0.036))) }
        }
        return Receipt(lines.sorted { $0.text < $1.text }, dateOrder: order)
    }
    func money(_ text: String) -> Decimal { Decimal(string: text)! }

    @Test func tellsSumsFromArticlesThatSoundLikeThem() {
        let receipt = read([("Shop", ""), ("Total Raisin Bran", "4.00"), ("Tax free wine", "9.00"), ("Tip Top bread", "2.00"),
                            ("Sub-Total", "15.00"), ("Sales tax 10%", "1.50"), ("Amount due", "16.50"), ("Visa", "16.50")])
        #expect(receipt.items.map(\.name) == ["Total Raisin Bran", "Tax free wine", "Tip Top bread"])
        #expect(receipt.subtotal == 15 && receipt.tax == money("1.5") && receipt.total == money("16.5"))
        #expect(receipt.addsUp == true)
    }

    @Test func aRowThatWasMissedDoesNotGoUnnoticed() {
        #expect(read([("Tea", "3.00"), ("Subtotal", "8.00"), ("Total", "8.00")]).addsUp == false)
        #expect(read([("Tea", "3.00"), ("Total", "8.00")]).addsUp == false)
        #expect(read([("Tea", "8.00"), ("Subtotal", "8.00"), ("Tax", "1.00"), ("Total", "8.50")]).addsUp == false)
        #expect(read([("Total", "8.00")]).addsUp == nil)
        #expect(read([("Tea", "8.00")]).total == nil)
        #expect(read([("Tea", "8.00")]).addsUp == nil)
    }

    @Test func readsASpanishReceiptWithTaxIncludedAndATip() {
        let receipt = read([("Fonda Doña Mari", ""), ("Enchiladas", "$ 1,120.00"), ("Agua de limón", "$45.50"), ("Subtotal", "$1,165.50"),
                            ("IVA incluido", "$160.76"), ("Propina", "$100.00"), ("Total a pagar", "$1,265.50 MXN"), ("Efectivo", "$1,300.00")])
        #expect(receipt.merchant == "Fonda Doña Mari")
        #expect(receipt.items == [.init("Enchiladas", 1120), .init("Agua de limón", money("45.5"))])
        #expect(receipt.tip == 100 && receipt.total == money("1265.5"))
        #expect(receipt.addsUp == true)
    }

    @Test func takesTheGrandTotalAndAddsTwoTaxes() {
        let receipt = read([("Dinner", "100.00"), ("GST", "5.00"), ("State tax", "7.00"), ("Total", "112.00"), ("Tip", "20.00"), ("Grand total", "132.00")])
        #expect(receipt.tax == 12 && receipt.total == 132 && receipt.addsUp == true)
    }

    @Test(arguments: [("1,234.50", "1234.50"), ("1.234,50", "1234.50"), ("€ 12,00", "12"), ("12.00-", "-12"), ("-$3.25", "-3.25"),
                      ("$-3.25", "-3.25"), ("12. 50", "12.50"), ("1 234 567.89", "1234567.89"), ("0.99 A", "0.99")])
    func readsAmounts(printed: String, value: String) {
        #expect(read([("Thing", printed)]).items == [.init("Thing", money(value))])
    }

    /// Read together, the 2 and the 150.00 would look like 2 150.00.
    @Test(arguments: [["Burger", "2", "150.00"], ["Burger 2", "150.00"], ["Burger 2 150.00"], ["Burger", "2", "$ 150.00"]])
    func aQuantityIsNotPartOfThePrice(columns: [String]) {
        let lines = columns.enumerated().map { TextLine($1, box: CGRect(x: 0.1 + 0.3 * Double($0), y: 0.1, width: 0.2, height: 0.04)) }
        #expect(Receipt(lines, dateOrder: .dayFirst).items == [.init("Burger 2", 150)])
    }

    @Test func numbersThatAreNoAmounts() {
        let receipt = read([("Shop", ""), ("Phone", "555-0100"), ("Table 12", ""), ("Guests", "4"), ("Weight", "0.125")])
        #expect(receipt.items.isEmpty)
    }

    @Test func datesFollowTheCountry() {
        func date(_ text: String, _ order: Receipt.DateOrder) -> [Int?] {
            let date = read([("Date", text)], order: order).date
            return [date?.year, date?.month, date?.day]
        }
        #expect(date("04/05/2026", .dayFirst) == [2026, 5, 4])
        #expect(date("04/05/2026", .monthFirst) == [2026, 4, 5])
        #expect(date("12/24/26", .dayFirst) == [2026, 12, 24])   // there is no 24th month
        #expect(date("24.12.2026", .monthFirst) == [2026, 12, 24])
        #expect(date("2026-02-28 18:04", .dayFirst) == [2026, 2, 28])
        #expect(date("31/02/2026", .dayFirst) == [nil, nil, nil])
        #expect(date("10.20.30.40", .dayFirst) == [nil, nil, nil])
    }

    /// Vision reads them when it is told to read Thai or Arabic. They are not understood, but nothing breaks.
    @Test func digitsOfOtherScripts() {
        let receipt = read([("วันที่ ๒๔/๑๒/2026", ""), ("ชาเย็น", "๑๒.๕๐"), ("٢٠٢٦-١٢-٢٤", ""), ("2026-๑๒-๒๔", "")])
        #expect(receipt.date == nil && receipt.items.isEmpty)
    }
}
