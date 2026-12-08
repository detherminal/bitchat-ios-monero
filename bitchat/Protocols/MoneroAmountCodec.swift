import Foundation

enum MoneroAmountCodec {
    private static let atomicUnitsPerXMR: UInt64 = 1_000_000_000_000

    /// Parses a decimal XMR amount without floating-point rounding.
    static func parse(_ input: String) -> UInt64? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value.contains(","), !value.contains(".") {
            value = value.replacingOccurrences(of: ",", with: ".")
        }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2,
              let whole = UInt64(parts[0]),
              parts.count == 1 || (!parts[1].isEmpty && parts[1].count <= 12),
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }

        let (wholeAtomic, multiplyOverflow) = whole.multipliedReportingOverflow(by: atomicUnitsPerXMR)
        guard !multiplyOverflow else { return nil }
        let fractionText = parts.count == 2 ? String(parts[1]) : ""
        let paddedFraction = fractionText + String(repeating: "0", count: 12 - fractionText.count)
        let fractionAtomic = UInt64(paddedFraction) ?? 0
        let (amount, addOverflow) = wholeAtomic.addingReportingOverflow(fractionAtomic)
        return addOverflow ? nil : amount
    }
}
