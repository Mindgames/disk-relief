import Darwin
import Foundation

struct DockerPolicy {
    let hours: Int
    let reserveGB: Int
    init(available: Int64) {
        if available < 20 * giB { hours = 0; reserveGB = 2 }
        else if available < 40 * giB { hours = 24; reserveGB = 4 }
        else { hours = 168; reserveGB = 8 }
    }
    var arguments: [String] {
        let limit = hours == 0 ? ["--max-used-space", "4GB"] : ["--filter", "until=\(hours)h"]
        return ["buildx", "prune", "--builder", "default", "--force", "--reserved-space", "\(reserveGB)GB",
                "--filter", "type!=exec.cachemount"] + limit
    }
}

struct DockerVolume: Decodable, Equatable {
    struct Usage: Decodable, Equatable { let RefCount: Int; let Size: Int64 }
    let Name: String
    let CreatedAt: String
    let Driver: String
    let Scope: String
    let Labels: [String: String]?
    let Options: [String: String]?
    let UsageData: Usage?

    var anonymous: Bool {
        Name.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil &&
        Labels == ["com.docker.volume.anonymous": ""] && Driver == "local" && Scope == "local" &&
        (Options ?? [:]).isEmpty && ISO8601DateFormatter().date(from: CreatedAt) != nil
    }
    func matches(_ other: DockerVolume) -> Bool {
        anonymous && other.anonymous && Name == other.Name && CreatedAt == other.CreatedAt
    }
}

struct DockerImage: Decodable, Equatable {
    let Id: String
    let RepoTags: [String]?
    let Containers: Int
    let Size: Int64
    let Created: TimeInterval

    var eligible: Bool {
        Containers == 0 && Id.range(of: "^sha256:[0-9a-f]{64}$", options: .regularExpression) != nil
    }
}

struct LocalDocker {
    let layout: Layout
    var commands: Commands { Commands(layout: layout) }
    private let binary = "/Applications/Docker.app/Contents/Resources/bin/docker"
    private var socket: String { layout.home + "/.docker/run/docker.sock" }

    private func cli(_ args: [String], timeout: TimeInterval = 12) -> CommandResult {
        let config = layout.support + "/.docker-" + UUID().uuidString
        guard mkdir(config, 0o700) == 0 else { return CommandResult(code: -1, output: "", errors: "") }
        defer { try? files.removeItem(atPath: config) }
        return commands.run(binary, ["--config", config, "--host", "unix://" + socket] + args, timeout: timeout)
    }

    var verified: Bool {
        guard let info = metadata(socket), kind(info) == S_IFSOCK, info.st_uid == layout.uid,
              physicalDirectory(layout.home + "/.docker/run")?.st_uid == layout.uid,
              files.isExecutableFile(atPath: binary) else { return false }
        let version = cli(["version", "--format", "{{.Server.Platform.Name}}"])
        return version.ok && version.output.hasPrefix("Docker Desktop ")
    }

    // Read only the requested category. Measuring every volume can take minutes.
    private func read<T: Decodable>(_ endpoint: String, timeout: Int = 15) -> T? {
        let result = commands.run("/usr/bin/curl", ["-q", "-fsS", "--max-time", String(timeout),
            "--unix-socket", socket, "http://localhost/" + endpoint], timeout: Double(timeout + 2))
        guard result.ok else { return nil }
        return try? JSONDecoder().decode(T.self, from: Data(result.output.utf8))
    }

    func volumes(measure: Bool) -> [DockerVolume]? {
        struct Response: Decodable { let Volumes: [DockerVolume]? }
        guard verified else { return nil }
        if measure {
            let data: Response? = read("system/df?type=volume", timeout: 240)
            return data?.Volumes?.filter { $0.anonymous && $0.UsageData?.RefCount == 0 }
        }
        let data: Response? = read("volumes?filters=%7B%22dangling%22%3A%5B%22true%22%5D%7D")
        return data?.Volumes?.filter { $0.anonymous }
    }

    func images() -> [DockerImage]? {
        struct Response: Decodable { let Images: [DockerImage]? }
        guard verified else { return nil }
        let data: Response? = read("system/df?type=image")
        return data?.Images?.filter { $0.eligible }
    }

    func remove(volumes selected: [DockerVolume]) -> Int {
        guard !selected.isEmpty, let current = volumes(measure: false) else { return 0 }
        let names = selected.filter { item in current.contains(where: item.matches) }.map(\.Name)
        var removed = 0
        for start in stride(from: 0, to: names.count, by: 32) {
            let batch = Array(names.dropFirst(start).prefix(32))
            // Never force. Docker refuses a volume attached since our last inventory.
            let result = cli(["volume", "rm", "--"] + batch, timeout: 90)
            removed += Set(result.output.split(separator: "\n").map(String.init)).intersection(batch).count
        }
        return removed
    }

    func remove(images selected: [DockerImage]) -> Int {
        guard !selected.isEmpty, let current = images() else { return 0 }
        return selected.filter { item in
            current.contains(item) && cli(["image", "rm", "--no-prune", "--", item.Id], timeout: 45).ok
        }.count
    }

    func cache(preview: Bool, available: Int64) -> String {
        guard verified else { return "Local Docker Desktop is unavailable." }
        let policy = DockerPolicy(available: available)
        let builder = cli(["buildx", "inspect", "default"])
        let lines = builder.output.split(separator: "\n").map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        guard builder.ok, lines.contains("Driver: docker"), lines.filter({ $0.hasPrefix("Endpoint:") }) == ["Endpoint: default"],
              lines.contains("Status: running") else { return "Docker's local builder could not be verified." }
        let rules = policy.hours == 0 ? "4 GB target, 2 GB reserve." : "Keep \(policy.reserveGB) GB and the last \(policy.hours)h of builds."
        if preview {
            struct Record: Decodable { let InUse: Bool; let Shared: Bool; let Size: Int64; let `Type`: String }
            struct Response: Decodable { let BuildCache: [Record]? }
            let data: Response? = read("system/df?type=build-cache")
            guard let records = data?.BuildCache else { return "Docker cache size unavailable. " + rules }
            let bytes = records.filter { !$0.InUse && !$0.Shared && $0.Type != "exec.cachemount" }
                .reduce(Int64(0)) { $0 + $1.Size }
            return "Docker build cache. \(bytesText(bytes)) unused and private before age and reserve limits. " + rules
        }
        let result = cli(policy.arguments, timeout: 120)
        guard result.ok else { return "Docker build cache cleanup \(result.problem)." }
        let total = result.output.split(separator: "\n").last { $0.hasPrefix("Total:") }
        return "Docker build cache. \(total.map(String.init) ?? "Prune completed.") " + rules
    }
}
