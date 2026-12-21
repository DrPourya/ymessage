import Foundation
import Testing
@testable import YMCore

@Test func onlyAHigherNumericVersionIsAnUpdate() {
    #expect(AppUpdate.isNewer("1.10.0", than: "1.9.9"))
    #expect(!AppUpdate.isNewer("1.3.9", than: "1.3.9"))
    #expect(!AppUpdate.isNewer("1.3.8", than: "1.3.9"))
    #expect(!AppUpdate.isNewer("2.0<script>", than: "1.3.9"))
    #expect(AppUpdate.version(in: Data(#"{"ios":"1.4.0"}"#.utf8), for: .ios) == "1.4.0")
    #expect(AppUpdate.version(in: Data("<html>".utf8), for: .mac) == nil)
}
