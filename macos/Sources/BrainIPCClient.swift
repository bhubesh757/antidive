import Foundation

enum BrainIPCError: Error {
    case nonLoopbackHost(String)
    case invalidStatus(Int, String)
    case invalidResponse
}

final class BrainIPCClient {
    private let baseURL: URL
    private let session: URLSession

    init(
        host: String = AntiDiveConstants.defaultIPCHost,
        port: Int = AntiDiveConstants.defaultIPCPort,
        session: URLSession = .shared
    ) throws {
        guard ["127.0.0.1", "localhost", "::1"].contains(host) else {
            throw BrainIPCError.nonLoopbackHost(host)
        }
        guard let url = URL(string: "http://\(host):\(port)") else {
            throw BrainIPCError.invalidResponse
        }
        self.baseURL = url
        self.session = session
    }

    func health() async throws -> HealthResponseDTO {
        let url = baseURL.appendingPathComponent("health")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 3.0

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw BrainIPCError.invalidResponse
        }
        guard http.statusCode == 200 else {
            throw BrainIPCError.invalidStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return try JSONDecoder().decode(HealthResponseDTO.self, from: data)
    }

    func fetchPolicy() async throws -> SafetyPolicyDTO {
        let url = baseURL.appendingPathComponent("policy")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 3.0

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw BrainIPCError.invalidResponse
        }
        guard http.statusCode == 200 else {
            throw BrainIPCError.invalidStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return try JSONDecoder().decode(SafetyPolicyDTO.self, from: data)
    }

    func sendAbort() async throws -> StatusResponseDTO {
        try await postEmpty(path: "abort")
    }

    func resetSession() async throws -> StatusResponseDTO {
        try await postEmpty(path: "reset")
    }

    private func postEmpty(path: String) async throws -> StatusResponseDTO {
        let url = baseURL.appendingPathComponent(path)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 3.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("{}".utf8)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw BrainIPCError.invalidResponse
        }
        guard http.statusCode == 200 else {
            throw BrainIPCError.invalidStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return try JSONDecoder().decode(StatusResponseDTO.self, from: data)
    }

    func step(snapshot: SnapshotDTO) async throws -> ActionCommandDTO {
        let url = baseURL.appendingPathComponent("step")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(snapshot)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw BrainIPCError.invalidResponse
        }
        guard http.statusCode == 200 else {
            throw BrainIPCError.invalidStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return try JSONDecoder().decode(ActionCommandDTO.self, from: data)
    }
}
