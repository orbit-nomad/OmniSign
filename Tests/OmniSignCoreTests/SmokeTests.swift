import Testing
import OmniSignCore

@Test func defaultPolicy() {
    #expect(healthLevel(remaining: 0, job: nil, policy: RenewalPolicy()) == .failed)
}
