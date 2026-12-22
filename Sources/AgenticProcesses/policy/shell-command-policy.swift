import Agentic
import Foundation
import Processes

public extension Shell {
    /// Trusted, host-injected policy for shell execution.
    /// Inject through CapabilityServices; without one, `.standard` applies and every command is privileged.
    struct CommandPolicy:
        Sendable
    {
        public let shell: String
        public let environment: ProcessEnvironment
        public let boundedPrograms: Set<String>
        public let defaultTimeoutSeconds: Int
        public let maximumTimeoutSeconds: Int
        public let outputLimit: Int
        public let resultCharacterLimit: Int

        public init(
            shell: String = "/bin/zsh",
            environment: ProcessEnvironment = Shell.CommandPolicy.inheritedEnvironment,
            boundedPrograms: Set<String> = [],
            defaultTimeoutSeconds: Int = 120,
            maximumTimeoutSeconds: Int = 600,
            outputLimit: Int = 16 * 1024 * 1024,
            resultCharacterLimit: Int = 30_000
        ) {
            self.shell = shell
            self.environment = environment
            self.boundedPrograms = boundedPrograms
            self.defaultTimeoutSeconds = defaultTimeoutSeconds
            self.maximumTimeoutSeconds = maximumTimeoutSeconds
            self.outputLimit = outputLimit
            self.resultCharacterLimit = resultCharacterLimit
        }

        public static let standard = Self()

        /// The host's environment without what only the host may hold: the
        /// terminal's program-resume token (`OSC7577_TOKEN`). A command that
        /// had it could register what the terminal runs after a restart.
        public static let inheritedEnvironment = ProcessEnvironment.inheritedUpdating([
            "OSC7577_TOKEN": nil,
        ])
    }
}

public extension Shell.CommandPolicy {
    /// Characters that let one command line run, chain, redirect or expand into something else.
    /// Quotes are not among them: with every other one refused, a quote
    /// only groups an argument (`git commit -m "one line"`).
    static let metacharacters: Set<Character> = [
        ";", "&", "|", "`", "$", "(", ")", "{", "}",
        "<", ">", "*", "?", "[", "]", "~", "!", "#",
        "\\", "\n", "\r",
    ]

    /// Never `.observe`: a command is `.boundedmutate` only when it is a plain
    /// invocation of a host-allowlisted program; everything else is `.privileged`.
    func risk(
        for command: String
    ) -> ActionRisk {
        guard let program = boundedProgram(for: command) else {
            return .privileged
        }

        return boundedPrograms.contains(program)
            ? .boundedmutate
            : .privileged
    }

    func boundedProgram(
        for command: String
    ) -> String? {
        guard !command.contains(where: Self.metacharacters.contains) else {
            return nil
        }

        // A quoted program name could hide what runs: the first word is plain.
        return command
            .split(whereSeparator: \.isWhitespace)
            .first
            .map(String.init)
            .flatMap { $0.contains(where: { $0 == "'" || $0 == "\"" }) ? nil : $0 }
    }

    func timeoutSeconds(
        requested: Int?,
        toolName: String
    ) throws -> Int {
        let seconds = requested ?? defaultTimeoutSeconds

        guard seconds <= maximumTimeoutSeconds else {
            throw AgenticProcessesToolError.timeoutExceedsMaximum(
                toolName: toolName,
                requested: seconds,
                maximum: maximumTimeoutSeconds
            )
        }

        return max(1, seconds)
    }
}
