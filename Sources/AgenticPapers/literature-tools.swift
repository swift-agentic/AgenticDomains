import Agentic
import Macros
import Papers
import PapersFrame
import Schema

public extension Literature.Tools {
    @JSONSchema
    struct Outcome: HashableResult {
        public let identifier: String
        /// downloaded; present: already in the folder; open: a copy is listed; blocked: listed as open but no PDF came; closed: no open copy; unknown: no source knows it.
        public let status: String
        public let title: String?
        /// The PDF's path.
        public let file: String?
        /// The service that listed the copy.
        public let source: String?
        /// Where a person can read it: through the library proxy when one is configured.
        public let page: String?
        /// Open copies listed.
        public let locations: [String]
        /// What failed on the way.
        public let notes: [String]

        init(
            _ outcome: PaperOutcome
        ) {
            identifier = outcome.identifier
            status = outcome.status.rawValue
            title = outcome.title
            file = outcome.file
            source = outcome.source
            page = outcome.proxied ?? outcome.page
            locations = outcome.locations
            notes = outcome.notes
        }
    }

    @Tool("search")
    struct Search {
        @JSONSchema
        public struct Input: HashableSource {
            /// A title, or words from it with an author or year.
            public let query: String
            /// How many results, 1 to 50; 10 when absent.
            public let limit: Int?

            public init(query: String, limit: Int? = nil) {
                self.query = query
                self.limit = limit
            }
        }

        @JSONSchema
        public struct Match: HashableResult {
            public let doi: String?
            public let title: String?
            public let authors: [String]
            public let year: Int?
            public let journal: String?
        }

        @JSONSchema
        public struct Output: HashableResult {
            public let matches: [Match]
        }

        public static let purpose =
            "Find papers by title, author or year in Crossref, best match first, to get a DOI. Metadata only."
        public static let risk: ActionRisk = .observe

        public init() {}

        public func call(_ input: Input, in context: CapabilityContext) async throws -> Output {
            let papers = try await Literature.configuration().finder.search(input.query, limit: max(1, min(input.limit ?? 10, 50)))
            return Output(matches: papers.map { paper in
                Match(
                    doi: paper.doi?.value,
                    title: paper.title,
                    authors: paper.authors.map { author in author.given.map { "\(author.family), \($0)" } ?? author.family },
                    year: paper.year,
                    journal: paper.journal
                )
            })
        }
    }

    @Tool("locate")
    struct Locate {
        @JSONSchema
        public struct Input: HashableSource {
            /// DOIs, URLs containing one, arXiv ids or pmid:<number>.
            public let papers: [String]

            public init(papers: [String]) {
                self.papers = papers
            }
        }

        @JSONSchema
        public struct Output: HashableResult {
            public let papers: [Outcome]
        }

        public static let purpose =
            "List the open copies of papers without downloading them."
        public static let risk: ActionRisk = .observe

        public init() {}

        public func call(_ input: Input, in context: CapabilityContext) async throws -> Output {
            let configuration = try Literature.configuration()
            let finder = configuration.finder
            var outcomes: [Outcome] = []
            for identifier in try input.papers.map({ try PaperIdentifier($0) }) {
                outcomes.append(Outcome(await configuration.locate(identifier, with: finder)))
            }
            return Output(papers: outcomes)
        }
    }

    @Tool("get")
    struct Get {
        @JSONSchema
        public struct Input: HashableSource {
            /// DOIs, URLs containing one, arXiv ids or pmid:<number>.
            public let papers: [String]
            /// Download papers that are already in the folder.
            public let again: Bool?

            public init(papers: [String], again: Bool? = nil) {
                self.papers = papers
                self.again = again
            }
        }

        @JSONSchema
        public struct Output: HashableResult {
            public let papers: [Outcome]
        }

        public static let purpose =
            "Download the first open copy of each paper into the owner's papers folder and return the PDF paths. Papers already there are not downloaded again. Open copies only; the others come back with the page where a person can read them."
        public static let risk: ActionRisk = .boundedmutate

        public init() {}

        public func preflight(_ input: Input, in context: CapabilityContext) async throws -> ToolPreflight {
            let folder = try Literature.shelf(of: Literature.configuration()).directory.path
            let identifiers = try input.papers.map { try PaperIdentifier($0).description }
            return ToolPreflight(
                tool: Self.definition.identifier,
                risk: Self.definition.risk,
                summary: "Download \(identifiers.joined(separator: ", ")) into \(folder)",
                access: .init(targets: [folder]),
                sideEffects: ["writes PDFs and papers.json under \(folder)"]
            )
        }

        public func call(_ input: Input, in context: CapabilityContext) async throws -> Output {
            let configuration = try Literature.configuration()
            let shelf = try Literature.shelf(of: configuration)
            let finder = configuration.finder
            var outcomes: [Outcome] = []
            for identifier in try input.papers.map({ try PaperIdentifier($0) }) {
                outcomes.append(Outcome(try await configuration.get(identifier, into: shelf, with: finder, again: input.again ?? false)))
            }
            return Output(papers: outcomes)
        }
    }

    @Tool("cite")
    struct Cite {
        @JSONSchema
        public struct Input: HashableSource {
            /// DOIs, URLs containing one, arXiv ids or pmid:<number>.
            public let papers: [String]

            public init(papers: [String]) {
                self.papers = papers
            }
        }

        @JSONSchema
        public struct Output: HashableResult {
            /// One BibTeX entry per paper, in the order asked.
            public let entries: [String]
        }

        public static let purpose =
            "Write BibTeX entries from the publisher's own metadata."
        public static let risk: ActionRisk = .observe

        public init() {}

        public func call(_ input: Input, in context: CapabilityContext) async throws -> Output {
            let finder = try Literature.configuration().finder
            var entries: [String] = []
            for identifier in try input.papers.map({ try PaperIdentifier($0) }) {
                entries.append(try await finder.describe(identifier).bibtex)
            }
            return Output(entries: entries)
        }
    }
}
