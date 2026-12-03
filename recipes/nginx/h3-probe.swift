// HTTP/3 client for the nginx smoke test: the runners' curl has no HTTP/3, Apple's URLSession has.
//
// Usage: h3-probe <https-url> <ca.pem> <expected body>
// Trusts only <ca.pem> (the smoke test's own CA), asks for HTTP/3 straight away (`assumesHTTP3Capable`) and exits 0
// only when the response came over h3 with exactly the expected body.
import Foundation
import Security

setvbuf(stdout, nil, _IONBF, 0)
setvbuf(stderr, nil, _IONBF, 0)

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("h3-probe: \(message)\n".utf8))
    exit(1)
}

let arguments = CommandLine.arguments
guard arguments.count == 4, let url = URL(string: arguments[1]) else { fail("usage: h3-probe <https-url> <ca.pem> <expected body>") }
let expected = arguments[3]

func certificate(pemAt path: String) -> SecCertificate {
    guard let pem = try? String(contentsOfFile: path, encoding: .utf8) else { fail("can't read \(path)") }
    let base64 = pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
    guard let der = Data(base64Encoded: base64), let certificate = SecCertificateCreateWithData(nil, der as CFData) else {
        fail("\(path) is not a PEM certificate")
    }
    return certificate
}

final class Probe: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let anchor: SecCertificate
    var protocolName: String?

    init(anchor: SecCertificate) {
        self.anchor = anchor
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        protocolName = metrics.transactionMetrics.last?.networkProtocolName
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        // Only the smoke test's CA: no system root, no user root.
        SecTrustSetAnchorCertificates(trust, [anchor] as CFArray)
        SecTrustSetAnchorCertificatesOnly(trust, true)
        var error: CFError?
        guard SecTrustEvaluateWithError(trust, &error) else {
            FileHandle.standardError.write(Data("h3-probe: certificate refused: \(String(describing: error))\n".utf8))
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

let probe = Probe(anchor: certificate(pemAt: arguments[2]))
let configuration = URLSessionConfiguration.ephemeral
configuration.urlCache = nil
let session = URLSession(configuration: configuration, delegate: probe, delegateQueue: nil)
var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
request.assumesHTTP3Capable = true

let body: String
let status: Int
do {
    let (data, response) = try await session.data(for: request)
    body = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    status = (response as? HTTPURLResponse)?.statusCode ?? 0
} catch {
    fail("request failed: \(error.localizedDescription)")
}
// Close the QUIC connection now, so nginx's graceful stop doesn't wait for its idle timeout.
session.invalidateAndCancel()

let name = probe.protocolName ?? "nil"
print("h3-probe: status=\(status) protocol=\(name) body=\(body)")
guard status == 200 else { fail("expected status 200, got \(status)") }
guard name == "h3" else { fail("expected protocol h3, got \(name)") }
guard body == expected else { fail("expected body '\(expected)', got '\(body)'") }
