import Testing
@testable import bitchat

struct MoneroMessageCardPresentationTests {
    @Test func formatsAtomicAmountsWithoutFloatingPointRounding() {
        #expect(MoneroMessageCardView.formattedAmount(1_000_000_000_000) == "1")
        #expect(MoneroMessageCardView.formattedAmount(1_234_000_000_001) == "1.234000000001")
        #expect(MoneroMessageCardView.formattedAmount(1) == "0.000000000001")
    }
}
