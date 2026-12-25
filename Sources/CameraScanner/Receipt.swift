import Foundation

/// A till receipt in English or Spanish, read from the lines of a scanned page.
///
/// Reading is by rules, so it can miss things. It never fills a gap with a guess: what it did not find is nil, and
/// `addsUp` tells whether the numbers it did find agree with each other.
public struct Receipt: Sendable, Equatable {
    public struct Item: Sendable, Equatable {
        public let name: String
        public let amount: Decimal
        public init(_ name: String, _ amount: Decimal) { (self.name, self.amount) = (name, amount) }
    }

    /// 04/05/2026 is the 4th of May in most countries and the 5th of April in the United States.
    public enum DateOrder: Sendable { case dayFirst, monthFirst }

    public private(set) var merchant: String?
    public private(set) var date: DateComponents?
    public private(set) var items: [Item] = []
    public private(set) var subtotal: Decimal?
    public private(set) var tax: Decimal?
    public private(set) var tip: Decimal?
    public private(set) var total: Decimal?

    public init(_ lines: [TextLine], dateOrder: DateOrder) {
        var inSummary = false
        for row in TextRow.rows(of: lines.map(Self.closingUp)).map(\.text) {
            if date == nil { date = Self.date(in: row, dateOrder) }
            guard let (name, amount) = Self.split(row) else {
                if merchant == nil, items.isEmpty, row.filter(\.isLetter).count >= 3 { merchant = row }
                continue
            }
            switch Self.meaning(of: name) {
            case .subtotal: subtotal = amount
            case .tax: tax = (tax ?? 0) + amount
            case .tip: tip = (tip ?? 0) + amount
            case .total: total = max(total ?? amount, amount)   // "total" and, below the tip, "grand total"
            case nil:
                // Below the first sum come cash, change and card slips, which are not items.
                if !inSummary, name.contains(where: \.isLetter) { items.append(Item(name, amount)) }
                continue
            }
            inSummary = true
        }
    }

    /// True when the items make the subtotal and the sums make the total, with tax added or already included.
    /// False means that a row was misread or missed: show the picture next to the numbers. Nil: nothing to compare.
    public var addsUp: Bool? {
        let sum = items.isEmpty ? nil : items.map(\.amount).reduce(0, +)
        guard let total, let base = subtotal ?? sum else { return nil }
        if let sum, sum != base { return false }
        let withTip = base + (tip ?? 0)
        return total == withTip || total == withTip + (tax ?? 0)
    }

    // MARK: Rows

    private enum Meaning { case subtotal, tax, tip, total }

    /// A row counts as a sum only if every word in it belongs there: "Total MXN" does, "Total Raisin Bran" is cereal.
    private static func meaning(of name: String) -> Meaning? {
        let words = Set(name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .split { !$0.isLetter }.map(String.init))
        func only(_ allowed: Set<String>, with one: Set<String>) -> Bool {
            !words.isDisjoint(with: one) && words.isSubset(of: allowed.union(one).union(filler))
        }
        if only(["sub", "total"], with: ["subtotal"]) || words == ["sub", "total"] { return .subtotal }
        if only(["sales", "state", "city", "local", "total"], with: ["tax", "vat", "iva", "gst", "hst", "ieps"]) { return .tax }
        if only(["service", "charge"], with: ["tip", "gratuity", "propina"]) || words == ["service", "charge"] { return .tip }
        if only(["grand", "amount", "balance", "due", "to", "pay", "pagar", "importe"], with: ["total"])
            || words == ["amount", "due"] || words == ["balance", "due"] { return .total }
        return nil
    }

    private static let filler: Set<String> = ["incl", "included", "incluido", "de", "a", "usd", "mxn", "eur", "gbp"]

    /// "1 250.00" is one number when it stands alone in its line. In "Burger 2 150.00" the 2 is how many were sold.
    private static func closingUp(_ line: TextLine) -> TextLine {
        let spaced = /[\s$€£\-]*\d{1,3}(?:\s\d{3})+[.,]\s?\d{2}-?(?:\s?[A-Z€]{1,3})?/.asciiOnlyDigits()
        guard line.text.wholeMatch(of: spaced) != nil else { return line }
        return TextLine(line.text.filter { !$0.isWhitespace }, box: line.box, confidence: line.confidence)
    }

    /// "Cafe latte   $ 1,250.00" becomes the name and the amount. Only numbers with two decimals are amounts.
    private static func split(_ row: String) -> (name: String, amount: Decimal)? {
        let pattern = /^(?<name>.*?)[\s$€£:]*(?<minus>-?)[$€£]?\s?(?<whole>\d{1,3}(?:[.,]\d{3})+|\d+)[.,]\s?(?<cents>\d{2})(?<after>-?)(?:\s?[A-Z€]{1,3})?$/.asciiOnlyDigits()
        guard let match = row.trimmingCharacters(in: .whitespaces).wholeMatch(of: pattern),
              let amount = Decimal(string: match.whole.filter(\.isNumber) + "." + match.cents) else { return nil }
        let negative = !match.minus.isEmpty || !match.after.isEmpty
        return (match.name.trimmingCharacters(in: .whitespaces), negative ? -amount : amount)
    }

    private static func date(in row: String, _ order: DateOrder) -> DateComponents? {
        if let match = row.firstMatch(of: /\b(20\d\d)[-\/.](\d{1,2})[-\/.](\d{1,2})\b/.asciiOnlyDigits()) {
            return valid(year: Int(match.1)!, month: Int(match.2)!, day: Int(match.3)!)
        }
        guard let match = row.firstMatch(of: /\b(\d{1,2})[-\/.](\d{1,2})[-\/.](20\d\d|\d\d)\b/.asciiOnlyDigits()) else { return nil }
        let (first, second, year) = (Int(match.1)!, Int(match.2)!, Int(match.3)! % 100 + 2000)
        let dayFirst = first > 12 || (order == .dayFirst && second <= 12)
        return dayFirst ? valid(year: year, month: second, day: first) : valid(year: year, month: first, day: second)
    }

    private static func valid(year: Int, month: Int, day: Int) -> DateComponents? {
        let date = DateComponents(calendar: Calendar(identifier: .gregorian), year: year, month: month, day: day)
        return date.isValidDate ? DateComponents(year: year, month: month, day: day) : nil
    }
}
