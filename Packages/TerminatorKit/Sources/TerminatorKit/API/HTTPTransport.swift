import Foundation

/// Sends one HTTP request. `APIClient` talks to the server only through this, so tests, previews
/// and UI tests can swap in ``FakeTerminatorServer`` instead of the network.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// The real transport: `URLSession`, whose work runs off the main thread.
public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()  // the task was cancelled (a sync stopped at log out)
        } catch let error as URLError {
            throw APIError(urlError: error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        return (data, http)
    }
}
