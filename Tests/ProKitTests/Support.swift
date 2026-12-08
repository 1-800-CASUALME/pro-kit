import Foundation
import os
@testable import ProKit

/// A transport that answers from a closure and records every request.
final class MockTransport: HTTPTransport {
    typealias Handler = @Sendable (_ action: String, _ body: [String: String]) throws -> (Int, Data)

    private let handler: OSAllocatedUnfairLock<Handler>
    private let log = OSAllocatedUnfairLock<[URLRequest]>(initialState: [])

    init(_ handler: @escaping Handler) {
        self.handler = OSAllocatedUnfairLock(initialState: handler)
    }

    /// Every request fails as if the Mac were offline.
    static var offline: MockTransport {
        MockTransport { _, _ in throw URLError(.notConnectedToInternet) }
    }

    func answer(_ handler: @escaping Handler) {
        self.handler.withLock { $0 = handler }
    }

    var requests: [URLRequest] { log.withLock { $0 } }
    var actions: [String] { requests.compactMap { $0.url?.lastPathComponent } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        log.withLock { $0.append(request) }
        let action = request.url?.lastPathComponent ?? ""
        let body = Self.flatBody(request)
        let (status, data) = try handler.withLock { $0 }(action, body)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (data, response)
    }

    /// The JSON body as strings, with nested objects flattened to `meta.key`.
    static func flatBody(_ request: URLRequest) -> [String: String] {
        guard let data = request.httpBody,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        var flat: [String: String] = [:]
        for (key, value) in object {
            if let nested = value as? [String: Any] {
                for (inner, innerValue) in nested { flat["\(key).\(inner)"] = "\(innerValue)" }
            } else {
                flat[key] = "\(value)"
            }
        }
        return flat
    }
}

/// A clock the test moves by hand.
final class TestClock: Sendable {
    private let state: OSAllocatedUnfairLock<Date>

    init(_ start: Date = Fixture.start) {
        state = OSAllocatedUnfairLock(initialState: start)
    }

    var now: Date { state.withLock { $0 } }

    func advance(days: Double) {
        state.withLock { $0 = $0.addingTimeInterval(days * 86_400) }
    }

    func advance(hours: Double) {
        state.withLock { $0 = $0.addingTimeInterval(hours * 3_600) }
    }
}

enum Fixture {
    static let start = Date(timeIntervalSince1970: 1_796_000_000) // 2026-11-29
    static let org = "6f3c1e2a-9b7d-4c1e-8a2f-0d5b7e9c1a3f"
    static let tiesBenefit = "2a9d4c6e-1b3f-4e5a-9c7d-8f0e2b4d6a1c"
    static let cueCloudBenefit = "7c1e3a5b-9d2f-4b6a-8e0c-2d4f6a8b0c1e"
    static let otherAppBenefit = "9e8d7c6b-5a4f-4e3d-8c2b-1a0f9e8d7c6b"
    static let keyID = "4b2d6f8a-0c1e-4a3b-9d5f-7e9a1c3b5d7f"
    static let activationID = "1d3f5b7a-9c0e-4f2a-8b4d-6e8a0c2e4f6b"
    static let customerID = "992fae2a-2a17-4b7a-8d9e-e287cf90131b"
    static let key = "TIES-1C285B2D-6CE6-4BC7-B8BE-ADB6A7E304DA"

    static func config(sandbox: Bool = true, apiVersion: String? = nil) -> ProConfig {
        ProConfig(
            appName: "Ties",
            organizationID: org,
            organizationSlug: "sanada-labs",
            benefits: [
                ProBenefit(id: tiesBenefit, plan: .oneTime, unlocks: ["drafts", "smart-lists"], productIDs: ["p-ties", "p-bundle"]),
                ProBenefit(id: cueCloudBenefit, plan: .subscription, unlocks: ["cloud"], productIDs: ["p-cloud"]),
            ],
            checkoutURL: URL(string: "https://example.com/checkout/ties")!,
            sandbox: sandbox,
            apiVersion: apiVersion,
            keychainService: "pro-kit.tests"
        )
    }

    /// A licence key as API 2026-10 returns it, every field present.
    static func licenseKey(
        benefit: String = tiesBenefit,
        expiresAt: String? = nil,
        activation: String? = activationID,
        extra: [String: Any] = [:]
    ) -> [String: Any] {
        var key: [String: Any] = [
            "id": keyID,
            "created_at": "2026-11-29T08:00:00.123456Z",
            "modified_at": NSNull(),
            "organization_id": org,
            "customer_id": customerID,
            "customer": [
                "id": customerID,
                "created_at": "2026-11-29T07:59:00Z",
                "modified_at": NSNull(),
                "metadata": [:] as [String: Any],
                "external_id": NSNull(),
                "email": "buyer@example.com",
                "email_verified": true,
                "type": "individual",
                "name": "Buyer",
                "billing_name": NSNull(),
                "billing_address": NSNull(),
                "tax_id": NSNull(),
                "organization_id": org,
                "deleted_at": NSNull(),
                "first_user_event_at": NSNull(),
                "avatar_url": NSNull(),
            ] as [String: Any],
            "member_id": NSNull(),
            "member": NSNull(),
            "benefit_id": benefit,
            "key": Fixture.key,
            "display_key": "****-E304DA",
            "status": "granted",
            "limit_activations": 3,
            "usage": 0,
            "limit_usage": NSNull(),
            "validations": 4,
            "last_validated_at": "2026-11-29T08:01:00.000000Z",
            "expires_at": expiresAt.map { $0 as Any } ?? NSNull(),
        ]
        if let activation {
            key["activation"] = [
                "id": activation,
                "license_key_id": keyID,
                "label": "Asim's MacBook Pro (ABC123)",
                "meta": ["install_id": "abc"],
                "created_at": "2026-11-29T08:00:30.000000Z",
                "modified_at": NSNull(),
            ] as [String: Any]
        }
        for (name, value) in extra { key[name] = value }
        return key
    }

    /// API 2027-01 adds the subscription or order that granted the key.
    static func subscriptionFields(periodEnd: String, cancelling: Bool, endsAt: String? = nil) -> [String: Any] {
        [
            "subscription_id": "5e7a9c1b-3d5f-4a7c-9e1b-3d5f7a9c1e3b",
            "subscription": [
                "id": "5e7a9c1b-3d5f-4a7c-9e1b-3d5f7a9c1e3b",
                "status": "active",
                "current_period_start": "2026-11-29T08:00:00.000000Z",
                "current_period_end": periodEnd,
                "cancel_at_period_end": cancelling,
                "ends_at": endsAt.map { $0 as Any } ?? NSNull(),
            ] as [String: Any],
            "order_id": NSNull(),
            "order": NSNull(),
        ]
    }

    static func validated(_ key: [String: Any] = licenseKey()) -> Data {
        json(key)
    }

    static func activationCreated(benefit: String = tiesBenefit, extra: [String: Any] = [:]) -> Data {
        var licenseKey = licenseKey(benefit: benefit, activation: nil, extra: extra)
        licenseKey.removeValue(forKey: "activation")
        return json([
            "id": activationID,
            "license_key_id": keyID,
            "label": "Asim's MacBook Pro (ABC123)",
            "meta": ["install_id": "abc"],
            "created_at": "2026-11-29T08:00:30.000000Z",
            "modified_at": NSNull(),
            "license_key": licenseKey,
        ])
    }

    static func error(_ type: String, _ detail: String) -> Data {
        json(["error": type, "detail": detail])
    }

    static func json(_ object: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }
}

extension Date {
    static func iso(_ text: String) -> Date { PolarDate.parse(text)! }
}
