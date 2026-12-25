import CoreGraphics
import Foundation
import Vision

public struct Barcode: Sendable, Equatable {
    public let text: String
    public let symbology: VNBarcodeSymbology
    public let box: CGRect

    public init(_ text: String, symbology: VNBarcodeSymbology, box: CGRect = .zero) {
        (self.text, self.symbology, self.box) = (text, symbology, box)
    }

    /// What the code means. Anybody can print a code, so nothing here is opened or joined by itself:
    /// show the person `host` or `network` and let them decide.
    public enum Content: Sendable, Equatable {
        /// An http or https address. `host` is where it really leads: `https://my-bank.com@evil.example` leads to
        /// `evil.example`, and letters from other alphabets that imitate Latin ones show up as `xn--…`. An address
        /// that hides such letters, or a slash, behind `%` is `text`.
        case link(URL, host: String)
        case wifi(network: String, password: String?, hidden: Bool)
        /// An article number with a correct check digit, written with 14 digits.
        case product(gtin: String)
        /// Everything else, including `javascript:`, `tel:` and the schemes of other apps.
        case text(String)
    }

    public var content: Content {
        switch symbology {
        case .ean13, .ean8, .itf14, .upce:
            let digits = symbology == .upce ? Self.expandUPCE(text) ?? text : text
            return Self.gtin(digits).map(Content.product) ?? .text(text)
        default:
            return Self.wifi(text) ?? Self.link(text) ?? .text(text)
        }
    }

    private static func link(_ text: String) -> Content? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(where: \.isWhitespace), let url = URL(string: trimmed),
              ["http", "https"].contains(url.scheme?.lowercased()),
              let host = url.host(percentEncoded: false), !host.isEmpty,
              host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-._:".contains($0)) }) else { return nil }
        return .link(url, host: host)
    }

    /// `WIFI:T:WPA;S:name;P:password;H:true;;` with `\` in front of `; , : " \` inside a value.
    private static func wifi(_ text: String) -> Content? {
        guard text.uppercased().hasPrefix("WIFI:") else { return nil }
        var fields: [String: String] = [:]
        var key = "", value = "", readsKey = true, escaped = false
        for character in text.dropFirst(5) + ";" {   // some writers leave out the last one
            if escaped {
                value.append(character)
                escaped = false
            } else if readsKey {
                if character == ":" { readsKey = false } else if character != ";" { key.append(character) }
            } else if character == "\\" {
                escaped = true
            } else if character == ";" {
                fields[key.uppercased()] = value
                (key, value, readsKey) = ("", "", true)
            } else {
                value.append(character)
            }
        }
        guard let network = fields["S"], !network.isEmpty else { return nil }
        let password = fields["T"]?.lowercased() == "nopass" ? nil : fields["P"]
        return .wifi(network: network, password: password.flatMap { $0.isEmpty ? nil : $0 },
                     hidden: fields["H"]?.lowercased() == "true")
    }

    private static func gtin(_ text: String) -> String? {
        let digits = text.compactMap { $0.isASCII ? $0.wholeNumberValue : nil }
        guard digits.count == text.count, [8, 12, 13, 14].contains(digits.count) else { return nil }
        let sum = digits.reversed().enumerated().map { $1 * ($0 % 2 == 0 ? 1 : 3) }.reduce(0, +)
        return sum % 10 == 0 ? String(repeating: "0", count: 14 - digits.count) + text : nil
    }

    /// UPC-E leaves out zeros of a UPC-A number; the last of its six digits says which.
    private static func expandUPCE(_ text: String) -> String? {
        guard text.count == 8 else { return nil }
        let c = Array(text), d = c[1...6].map(String.init)
        let body = switch d[5] {
        case "0", "1", "2": d[0] + d[1] + d[5] + "0000" + d[2] + d[3] + d[4]
        case "3": d[0] + d[1] + d[2] + "00000" + d[3] + d[4]
        case "4": d[0] + d[1] + d[2] + d[3] + "00000" + d[4]
        default: d[0] + d[1] + d[2] + d[3] + d[4] + "0000" + d[5]
        }
        return "\(c[0])\(body)\(c[7])"
    }
}
