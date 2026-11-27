import Foundation
import AppKit
import Combine

/// Credentials produced by OpenCode Console's device-authorization flow.
struct OpenCodeTokens {
    let access: String
    let refresh: String
    let expiresAt: Date
    let orgID: String?
    let email: String?
}

/// Device-authorization login for OpenCode Console.
///
/// Uses the same public OAuth client (`opencode-cli`) that `opencode auth login`
/// uses, so no client secret is involved:
///
///   1. POST /auth/device/code  → user code + verification URL
///   2. the user approves the code in a browser
///   3. POST /auth/device/token → access + refresh token
///
/// The access token is a 30-day `st_…` bearer token for
/// `https://opencode.ai/console/api`.
final class OpenCodeLogin: ObservableObject {
    @Published private(set) var userCode: String?
    @Published private(set) var isWaiting = false
    @Published private(set) var error: String?
    @Published private(set) var succeeded = false

    private static let baseURL = "https://opencode.ai/console"
    private static let clientID = "opencode-cli"
    private static let deviceGrant = "urn:ietf:params:oauth:grant-type:device_code"
    private static let fallbackLifetime: TimeInterval = 30 * 24 * 60 * 60

    private var deviceCode: String?
    private var verificationURL: URL?
    private var interval: TimeInterval = 5
    private var deadline = Date.distantFuture
    private var cancelled = false
    private var pollWork: DispatchWorkItem?

    deinit { pollWork?.cancel() }

    // MARK: - Public API

    func start(completion: @escaping (Result<OpenCodeTokens, Error>) -> Void) {
        cancel()
        cancelled = false
        isWaiting = true
        succeeded = false
        error = nil
        userCode = nil
        verificationURL = nil

        Self.post("/auth/device/code",
                  json: ["client_id": Self.clientID, "supports_org_scope": true]) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, !self.cancelled else { return }
                switch result {
                case .failure(let failure):
                    self.finish(.failure(failure), completion: completion)
                case .success(let (status, data)):
                    guard status == 200,
                          let code = try? Self.decoder.decode(DeviceCode.self, from: data) else {
                        self.finish(.failure(LoginError(Self.describe(status: status, data: data))),
                                    completion: completion)
                        return
                    }
                    self.deviceCode = code.deviceCode
                    self.userCode = code.userCode
                    self.verificationURL = URL(string: code.verificationUriComplete,
                                               relativeTo: URL(string: Self.baseURL + "/"))?.absoluteURL
                    self.interval = max(TimeInterval(code.interval), 1)
                    self.deadline = Date().addingTimeInterval(TimeInterval(code.expiresIn))
                    self.schedulePoll(completion: completion)
                }
            }
        }
    }

    func cancel() {
        cancelled = true
        pollWork?.cancel()
        pollWork = nil
        isWaiting = false
    }

    /// Reopens the approval page without restarting the flow.
    func openVerificationPage() {
        guard let verificationURL else { return }
        NSWorkspace.shared.open(verificationURL)
    }

    /// Exchanges a refresh token for a new access token. Called from `AccountUsage`.
    static func refresh(_ refreshToken: String,
                        completion: @escaping (Result<OpenCodeTokens, Error>) -> Void) {
        post("/auth/device/token",
             json: ["grant_type": "refresh_token",
                    "refresh_token": refreshToken,
                    "client_id": clientID]) { result in
            switch result {
            case .failure(let failure):
                completion(.failure(failure))
            case .success(let (status, data)):
                guard status == 200,
                      let token = try? decoder.decode(TokenResponse.self, from: data),
                      let access = token.accessToken else {
                    let code = errorCode(from: data) ?? "HTTP \(status)"
                    let message = code == "invalid_grant" ? "Sign in again" : "Refresh failed: \(code)"
                    completion(.failure(LoginError(message)))
                    return
                }
                completion(.success(OpenCodeTokens(
                    access: access,
                    refresh: token.refreshToken ?? refreshToken,
                    expiresAt: Date().addingTimeInterval(TimeInterval(token.expiresIn ?? Int(fallbackLifetime))),
                    orgID: token.orgId,
                    email: nil)))
            }
        }
    }

    // MARK: - Polling

    private func schedulePoll(completion: @escaping (Result<OpenCodeTokens, Error>) -> Void) {
        guard !cancelled else { return }
        let work = DispatchWorkItem { [weak self] in self?.poll(completion: completion) }
        pollWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: work)
    }

    private func poll(completion: @escaping (Result<OpenCodeTokens, Error>) -> Void) {
        guard !cancelled, let deviceCode else { return }
        guard Date() < deadline else {
            finish(.failure(LoginError("Login timed out — try again")), completion: completion)
            return
        }

        Self.post("/auth/device/token",
                  json: ["grant_type": Self.deviceGrant,
                         "device_code": deviceCode,
                         "client_id": Self.clientID]) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, !self.cancelled else { return }
                switch result {
                case .failure:
                    // Transient network hiccup — keep polling until the code expires.
                    self.schedulePoll(completion: completion)
                case .success(let (status, data)):
                    if status == 200,
                       let token = try? Self.decoder.decode(TokenResponse.self, from: data),
                       token.accessToken != nil {
                        self.completeLogin(token, completion: completion)
                        return
                    }
                    switch Self.errorCode(from: data) {
                    case "authorization_pending":
                        self.schedulePoll(completion: completion)
                    case "slow_down":
                        self.interval += 5
                        self.schedulePoll(completion: completion)
                    case "access_denied", "authorization_denied":
                        self.finish(.failure(LoginError("Login was denied")), completion: completion)
                    case "expired_token":
                        self.finish(.failure(LoginError("Code expired — try again")), completion: completion)
                    default:
                        self.finish(.failure(LoginError(Self.describe(status: status, data: data))),
                                    completion: completion)
                    }
                }
            }
        }
    }

    private func completeLogin(_ token: TokenResponse,
                               completion: @escaping (Result<OpenCodeTokens, Error>) -> Void) {
        guard let access = token.accessToken else {
            finish(.failure(LoginError("Login did not return a token")), completion: completion)
            return
        }
        let expiresAt = Date().addingTimeInterval(
            TimeInterval(token.expiresIn ?? Int(Self.fallbackLifetime)))

        // The console's /api/user endpoint supplies the label shown in the popover.
        Self.fetchEmail(access: access) { [weak self] email in
            DispatchQueue.main.async {
                guard let self, !self.cancelled else { return }
                self.finish(.success(OpenCodeTokens(
                    access: access,
                    refresh: token.refreshToken ?? "",
                    expiresAt: expiresAt,
                    orgID: token.orgId,
                    email: email)), completion: completion)
            }
        }
    }

    private func finish(_ result: Result<OpenCodeTokens, Error>,
                        completion: @escaping (Result<OpenCodeTokens, Error>) -> Void) {
        isWaiting = false
        pollWork?.cancel()
        pollWork = nil
        if case .failure(let failure) = result {
            error = failure.localizedDescription
        } else {
            succeeded = true
        }
        completion(result)
    }

    // MARK: - Transport

    private struct DeviceCode: Decodable {
        let deviceCode: String
        let userCode: String
        let verificationUriComplete: String
        let expiresIn: Int
        let interval: Int
    }

    private struct TokenResponse: Decodable {
        let accessToken: String?
        let refreshToken: String?
        let expiresIn: Int?
        let orgId: String?
    }

    private struct LoginError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private static func post(_ path: String, json: [String: Any],
                             completion: @escaping (Result<(Int, Data), Error>) -> Void) {
        guard let url = URL(string: baseURL + path) else {
            completion(.failure(LoginError("Invalid URL")))
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try? JSONSerialization.data(withJSONObject: json)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        URLSession.shared.dataTask(with: request) { data, response, failure in
            if let failure {
                completion(.failure(failure))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                completion(.failure(LoginError("Invalid response")))
                return
            }
            completion(.success((http.statusCode, data ?? Data())))
        }.resume()
    }

    private static func fetchEmail(access: String, completion: @escaping (String?) -> Void) {
        guard let url = URL(string: baseURL + "/api/user") else {
            completion(nil)
            return
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        URLSession.shared.dataTask(with: request) { data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                completion(nil)
                return
            }
            completion(json["email"] as? String)
        }.resume()
    }

    private static func errorCode(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json["error"] as? String
    }

    private static func describe(status: Int, data: Data) -> String {
        guard let code = errorCode(from: data) else { return "Login failed (HTTP \(status))" }
        return "Login failed: \(code.replacingOccurrences(of: "_", with: " "))"
    }
}
