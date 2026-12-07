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

    func clear() {
        phase = .idle
        symbol = ""
    }

    func load(document: OpenDocument, position: Position, symbol: String, service: LanguageServerService) {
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
