import AuthenticationServices
import Foundation
import OtokuraCore
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Abstraction over interactive browser OAuth2 authorization (`ASWebAuthenticationSession`).
public protocol OAuthWebAuthenticator: Sendable {
    /// Presents `url` to the user and returns the redirected callback URL matching `callbackScheme`.
    func authenticate(url: URL, callbackScheme: String) async throws -> URL
}

/// Abstraction over HTTP request execution for OAuth token exchange and cloud REST APIs.
public protocol OAuthHTTPTransport: Sendable {
    /// Performs `request` and returns the response body and `HTTPURLResponse`.
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Production `OAuthHTTPTransport` backed by `URLSession`.
public final class URLSessionHTTPTransport: OAuthHTTPTransport, @unchecked Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw CloudProviderError.network(description: "Non-HTTP response")
            }
            return (data, http)
        } catch let error as CloudProviderError {
            throw error
        } catch let error as URLError {
            switch error.code {
            case .cancelled:
                throw CloudProviderError.cancelled
            case .timedOut:
                throw CloudProviderError.timedOut
            default:
                throw CloudProviderError.network(description: error.localizedDescription)
            }
        } catch is CancellationError {
            throw CloudProviderError.cancelled
        } catch {
            throw CloudProviderError.network(description: error.localizedDescription)
        }
    }
}

/// Production `OAuthWebAuthenticator` backed by `ASWebAuthenticationSession`.
public final class ASWebAuthSessionAuthenticator: OAuthWebAuthenticator, @unchecked Sendable {
    private let prefersEphemeralWebBrowserSession: Bool

    public init(prefersEphemeralWebBrowserSession: Bool = false) {
        self.prefersEphemeralWebBrowserSession = prefersEphemeralWebBrowserSession
    }

    public func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        try await startSessionOnMainActor(url: url, callbackScheme: callbackScheme)
    }

    @MainActor
    private func startSessionOnMainActor(url: URL, callbackScheme: String) async throws -> URL {
        let contextProvider = DefaultPresentationContextProvider()
        return try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: callbackScheme
            ) { callbackURL, error in
                // Retain contextProvider until the callback runs.
                _ = contextProvider
                if let authError = error as? ASWebAuthenticationSessionError,
                   authError.code == .canceledLogin {
                    continuation.resume(throwing: CloudProviderError.cancelled)
                    return
                }
                if let error {
                    continuation.resume(
                        throwing: CloudProviderError.network(description: error.localizedDescription)
                    )
                    return
                }
                guard let callbackURL else {
                    continuation.resume(
                        throwing: CloudProviderError.unauthorized(provider: "OAuth")
                    )
                    return
                }
                continuation.resume(returning: callbackURL)
            }
            session.presentationContextProvider = contextProvider
            session.prefersEphemeralWebBrowserSession = prefersEphemeralWebBrowserSession
            if !session.start() {
                continuation.resume(
                    throwing: CloudProviderError.unsupportedOperation(
                        description: "Unable to start ASWebAuthenticationSession"
                    )
                )
            }
        }
    }
}

@MainActor
private final class DefaultPresentationContextProvider: NSObject,
    ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let keyWindow = scenes.flatMap(\.windows).first(where: \.isKeyWindow) {
            return keyWindow
        }
        if let firstScene = scenes.first {
            return UIWindow(windowScene: firstScene)
        }
        return ASPresentationAnchor()
        #elseif canImport(AppKit)
        return NSApplication.shared.keyWindow ?? NSWindow()
        #else
        return ASPresentationAnchor()
        #endif
    }
}
