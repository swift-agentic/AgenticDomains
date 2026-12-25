import Agentic
import Papers
import PapersFrame

/// Open copies of papers, over the sources in `.config/papers/*.frame`.
@Domain("papers")
public enum Literature {}

extension Literature {
    /// Read on every call, so an edited file applies at once.
    static func configuration() throws -> PapersConfiguration {
        try PapersConfiguration.load()
    }

    /// The configured folder. An agent has no current folder to fall back on.
    static func shelf(
        of configuration: PapersConfiguration
    ) throws -> PaperShelf {
        guard let output = configuration.output else {
            throw PapersError.configuration(
                file: PapersConfiguration.directory().appendingPathComponent("settings.frame").path,
                reason: ".output is not set, so there is no folder to save papers in"
            )
        }
        return PaperShelf(output)
    }
}
