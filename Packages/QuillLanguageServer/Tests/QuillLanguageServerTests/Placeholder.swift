import Testing
@testable import QuillLanguageServer

@Test func framerRoundTrip() {
    let body = Data("{\"jsonrpc\":\"2.0\"}".utf8)
    var framer = MessageFramer()
    framer.append(MessageFramer.encode(body))
    #expect(framer.next() == body)
}
