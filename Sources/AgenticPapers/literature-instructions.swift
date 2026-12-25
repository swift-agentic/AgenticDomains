import Agentic

public extension Literature.Instructions {
    @Instruction
    enum Sourcing: Instruction {
        public static let content = """
        Get source papers with the papers tools. Find a DOI with
        \(Literature.Tools.Search.identifier.rawValue) and compare title, authors and
        year before using it; never write a DOI from memory. A paper that is
        `blocked` or `closed` was not read: say so and give its page to the
        owner, and do not describe its contents from the title. Downloaded
        PDFs are read with the pdf tools. Note the version: an accepted or
        submitted manuscript can differ from the published paper.
        """
    }
}
