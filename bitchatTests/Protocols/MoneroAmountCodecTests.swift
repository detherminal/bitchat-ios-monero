import Testing
@testable import bitchat

struct MoneroAmountCodecTests {
    @Test func parsesXMRAmountsExactlyToAtomicUnits() {
        #expect(MoneroAmountCodec.parse("1") == 1_000_000_000_000)
        #expect(MoneroAmountCodec.parse("0.000000000001") == 1)
        #expect(MoneroAmountCodec.parse("3.140000000001") == 3_140_000_000_001)
        #expect(MoneroAmountCodec.parse(" 2,5 ") == 2_500_000_000_000)
    }

    @Test func rejectsRoundedOrAmbiguousXMRAmounts() {
        #expect(MoneroAmountCodec.parse("") == nil)
        #expect(MoneroAmountCodec.parse("-1") == nil)
        #expect(MoneroAmountCodec.parse("1e-12") == nil)
        #expect(MoneroAmountCodec.parse("0.0000000000001") == nil)
        #expect(MoneroAmountCodec.parse("1.") == nil)
        #expect(MoneroAmountCodec.parse("1,2.3") == nil)
        #expect(MoneroAmountCodec.parse("１") == nil)
    }
}
