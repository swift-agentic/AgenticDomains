import Agentic
import Foundation

public extension Shell {
    /// Passes a running command's output on as tool observations, so the
    /// host can show it before the command ends. Output is passed in
    /// pieces of some size or age, not per write: a build that prints ten
    /// thousand lines must not become ten thousand log entries.
    actor OutputRelay {
        /// Bytes held before a piece is passed on.
        static let pieceBytes = 4 * 1024
        /// How long output may wait for more before it is passed on.
        static let pieceAge: Duration = .milliseconds(250)
        /// Bytes passed on per stream; the tool's result still has the tail.
        static let limit = 1024 * 1024

        private let kind: ToolResultObservation.Kind
        private var held = Data()
        private var passed = 0
        private var lastPassed = ContinuousClock.now
        private var limited = false

        public init(
            kind: ToolResultObservation.Kind
        ) {
            self.kind = kind
        }

        public func receive(
            _ data: Data
        ) async {
            guard !limited else { return }
            held.append(data)
            let aged = ContinuousClock.now - lastPassed >= Self.pieceAge
            guard held.count >= Self.pieceBytes || aged else { return }
            await pass()
        }

        /// The command ended: what is still held goes out.
        public func finish() async {
            guard !limited else { return }
            await pass()
        }

        private func pass() async {
            guard !held.isEmpty else { return }
            // Bytes that do not end a character wait for the rest of it;
            // bytes that are no text at all go out as replacement characters.
            var piece = held
            var rest = Data()
            while !piece.isEmpty, rest.count < 3, String(data: piece, encoding: .utf8) == nil {
                rest.insert(piece.removeLast(), at: 0)
            }
            let text: String
            if let decoded = String(data: piece, encoding: .utf8) {
                text = decoded
                held = rest
            } else {
                text = String(decoding: held, as: UTF8.self)
                held = Data()
            }
            guard !text.isEmpty else { return }
            passed += text.utf8.count
            lastPassed = .now
            await ToolExecutionObservations.emit(.init(kind: kind, content: text))
            if passed >= Self.limit {
                limited = true
                held = Data()
                await ToolExecutionObservations.emit(
                    .init(kind: kind, content: "\n[… more output follows; the result keeps its tail …]\n")
                )
            }
        }
    }
}
