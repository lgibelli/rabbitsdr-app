import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Says who asks, wherever the app goes online.
let userAgent = "RabbitSDR/\(appVersion) (+https://rabbitsdr.com)"

extension URLSessionConfiguration {
    /// Says which app asks and nothing more: not which languages this Mac speaks, and it takes no cookies.
    func discreet(_ more: [String: String] = [:]) -> URLSessionConfiguration {
        httpAdditionalHeaders = ["User-Agent": userAgent, "Accept-Language": "en"].merging(more) { $1 }
        httpCookieStorage = nil; httpShouldSetCookies = false; httpCookieAcceptPolicy = .never
        return self
    }
}
