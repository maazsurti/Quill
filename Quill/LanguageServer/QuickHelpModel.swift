import LanguageServerProtocol
import Observation

@MainActor
@Observable
final class QuickHelpModel {
    enum Phase: Equatable {
        case idle
        case loading
        case content(String)
        case failed
    }

    var phase: Phase = .idle
    var symbol = ""

    var isActive: Bool {
        switch phase {
        case .idle, .failed: false
        case .loading, .content: true
        }
    }

    @ObservationIgnored private var lastRequest: Request?

    private struct Request {
        let document: OpenDocument
        let position: Position
        let symbol: String
        let service: LanguageServerService
    }

    func clear() {
        phase = .idle
        symbol = ""
        lastRequest = nil
    }

    func retry() {
        guard let lastRequest else { return }
        load(document: lastRequest.document, position: lastRequest.position, symbol: lastRequest.symbol, service: lastRequest.service)
    }

    func load(document: OpenDocument, position: Position, symbol: String, service: LanguageServerService) {
        lastRequest = Request(document: document, position: position, symbol: symbol, service: service)
        let request = symbol
        self.symbol = symbol
        phase = .loading
        Task {
            guard let hover = await service.hoverWhenReady(url: document.url, position: position, timeout: .seconds(3)) else {
                guard self.symbol == request else { return }
                phase = .failed
                return
            }
            guard self.symbol == request else { return }
            let markdown = QuickHelp.markdown(from: hover)
            phase = markdown.isEmpty ? .failed : .content(markdown)
        }
    }
}
