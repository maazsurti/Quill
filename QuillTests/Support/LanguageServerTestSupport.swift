import LanguageServerProtocol

enum LanguageServerServiceTestCapabilities {
    static let client = ClientCapabilities(
        workspace: nil,
        textDocument: TextDocumentClientCapabilities(
            completion: CompletionClientCapabilities(
                dynamicRegistration: false,
                completionItem: CompletionClientCapabilities.CompletionItem(
                    snippetSupport: true,
                    documentationFormat: [.markdown, .plaintext]
                )
            ),
            hover: HoverClientCapabilities(dynamicRegistration: false, contentFormat: [.markdown, .plaintext])
        ),
        window: nil,
        general: nil,
        experimental: nil
    )
}
