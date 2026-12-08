import Foundation
import Testing
@testable import ProKit

@Suite("Polar licence-key client")
struct PolarLicenseClientTests {
    @Test("activate posts to the public customer-portal endpoint with no token")
    func activateRequest() async throws {
        let transport = MockTransport { action, _ in
            #expect(action == "activate")
            return (200, Fixture.activationCreated())
        }
        let client = PolarLicenseClient(config: Fixture.config(sandbox: true), transport: transport)

        let info = try await client.activate(
            key: Fixture.key,
            label: "Asim's MacBook Pro (ABC123)",
            meta: ["install_id": "abc", "app": "Ties", "empty": ""]
        )

        let request = try #require(transport.requests.first)
        #expect(request.url?.absoluteString == "https://sandbox-api.polar.sh/v1/customer-portal/license-keys/activate")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "Polar-Version") == nil)

        let body = MockTransport.flatBody(request)
        #expect(body["key"] == Fixture.key)
        #expect(body["organization_id"] == Fixture.org)
        #expect(body["label"] == "Asim's MacBook Pro (ABC123)")
        #expect(body["meta.install_id"] == "abc")
        #expect(body["meta.app"] == "Ties")
        #expect(body["meta.empty"] == nil, "Polar rejects empty meta strings")

        #expect(info.activationID == Fixture.activationID)
        #expect(info.benefitID == Fixture.tiesBenefit)
        #expect(info.displayKey == "****-E304DA")
        #expect(info.limitActivations == 3)
        #expect(info.expiresAt == nil)
        #expect(info.plan == nil, "API 2026-10 doesn't say how the key was granted")
    }

    @Test("production uses api.polar.sh and a pinned version sends Polar-Version")
    func productionAndPinnedVersion() async throws {
        let transport = MockTransport { _, _ in (200, Fixture.validated()) }
        let client = PolarLicenseClient(config: Fixture.config(sandbox: false, apiVersion: "2026-10"), transport: transport)

        _ = try await client.validate(key: Fixture.key, activationID: Fixture.activationID, benefitID: Fixture.tiesBenefit)

        let request = try #require(transport.requests.first)
        #expect(request.url?.absoluteString == "https://api.polar.sh/v1/customer-portal/license-keys/validate")
        #expect(request.value(forHTTPHeaderField: "Polar-Version") == "2026-10")
    }

    @Test("validate sends the activation and benefit, and reads the matched activation")
    func validateRequest() async throws {
        let transport = MockTransport { _, _ in (200, Fixture.validated()) }
        let client = PolarLicenseClient(config: Fixture.config(), transport: transport)

        let info = try await client.validate(key: Fixture.key, activationID: Fixture.activationID, benefitID: Fixture.tiesBenefit)

        let body = MockTransport.flatBody(try #require(transport.requests.first))
        #expect(body["key"] == Fixture.key)
        #expect(body["organization_id"] == Fixture.org)
        #expect(body["activation_id"] == Fixture.activationID)
        #expect(body["benefit_id"] == Fixture.tiesBenefit)
        #expect(body["increment_usage"] == nil)
        #expect(info.activationID == Fixture.activationID)
        #expect(info.customerID == Fixture.customerID)
    }

    @Test("validate leaves out optional fields it doesn't have")
    func validateOmitsNil() async throws {
        let transport = MockTransport { _, _ in (200, Fixture.validated()) }
        let client = PolarLicenseClient(config: Fixture.config(), transport: transport)

        _ = try await client.validate(key: Fixture.key, activationID: nil, benefitID: nil)

        let body = MockTransport.flatBody(try #require(transport.requests.first))
        #expect(Set(body.keys) == ["key", "organization_id"])
    }

    @Test("API 2027-01 fields give the plan and the subscription's dates")
    func subscriptionFields() async throws {
        let renewing = Fixture.validated(Fixture.licenseKey(extra: Fixture.subscriptionFields(
            periodEnd: "2026-12-29T08:00:00.000000Z", cancelling: false
        )))
        let cancelling = Fixture.validated(Fixture.licenseKey(extra: Fixture.subscriptionFields(
            periodEnd: "2026-12-29T08:00:00.000000Z", cancelling: true, endsAt: "2026-12-29T08:00:00.000000Z"
        )))
        let oneTime = Fixture.validated(Fixture.licenseKey(extra: [
            "order_id": "8a0c2e4f-6b8d-4f1a-9c3e-5a7c9e1b3d5f", "subscription_id": NSNull(),
        ]))

        let transport = MockTransport { _, _ in (200, renewing) }
        let client = PolarLicenseClient(config: Fixture.config(), transport: transport)

        let a = try await client.validate(key: Fixture.key, activationID: nil, benefitID: nil)
        #expect(a.plan == .subscription)
        #expect(a.renewsAt == .iso("2026-12-29T08:00:00Z"))
        #expect(a.subscriptionEndsAt == nil)

        transport.answer { _, _ in (200, cancelling) }
        let b = try await client.validate(key: Fixture.key, activationID: nil, benefitID: nil)
        #expect(b.plan == .subscription)
        #expect(b.renewsAt == nil)
        #expect(b.subscriptionEndsAt == .iso("2026-12-29T08:00:00Z"))

        transport.answer { _, _ in (200, oneTime) }
        let c = try await client.validate(key: Fixture.key, activationID: nil, benefitID: nil)
        #expect(c.plan == .oneTime)
    }

    @Test("deactivate accepts 204 with no body")
    func deactivate() async throws {
        let transport = MockTransport { action, body in
            #expect(action == "deactivate")
            #expect(body["activation_id"] == Fixture.activationID)
            return (204, Data())
        }
        let client = PolarLicenseClient(config: Fixture.config(), transport: transport)
        try await client.deactivate(key: Fixture.key, activationID: Fixture.activationID)
        #expect(transport.requests.count == 1)
    }

    @Test("errors are sorted by what the app should do", arguments: [
        (404, Fixture.error("ResourceNotFound", "License key not found"), PolarError.notFound(detail: "License key not found")),
        (403, Fixture.error("NotPermitted", "License key activation limit reached"), .notPermitted(detail: "License key activation limit reached")),
        (400, Fixture.error("BadRequest", "Usage limit exceeded"), .rejected(status: 400, detail: "Usage limit exceeded")),
        (422, Fixture.json(["detail": [["loc": ["body", "organization_id"], "msg": "bad uuid", "type": "uuid_parsing"]]]),
         .rejected(status: 422, detail: "")),
        (404, Fixture.json(["detail": "Not Found"]), .unreachable("HTTP 404: Not Found")),
        (500, Data("oops".utf8), .unreachable("HTTP 500")),
        (429, Data(), .unreachable("HTTP 429")),
    ] as [(Int, Data, PolarError)])
    func errorMapping(status: Int, body: Data, expected: PolarError) async {
        let transport = MockTransport { _, _ in (status, body) }
        let client = PolarLicenseClient(config: Fixture.config(), transport: transport)
        await #expect(throws: expected) {
            _ = try await client.validate(key: Fixture.key, activationID: nil, benefitID: nil)
        }
    }

    @Test("a 200 carrying a status other than granted is a final no")
    func nonGrantedStatus() async {
        let body = Fixture.validated(Fixture.licenseKey(extra: ["status": "revoked"]))
        let client = PolarLicenseClient(config: Fixture.config(), transport: MockTransport { _, _ in (200, body) })
        await #expect(throws: PolarError.notFound(detail: "License key status is revoked.")) {
            _ = try await client.validate(key: Fixture.key, activationID: nil, benefitID: nil)
        }
    }

    @Test("a network failure is unreachable, never a verdict")
    func networkFailure() async {
        let client = PolarLicenseClient(config: Fixture.config(), transport: MockTransport.offline)
        do {
            _ = try await client.validate(key: Fixture.key, activationID: nil, benefitID: nil)
            Issue.record("expected a throw")
        } catch {
            guard case .unreachable = error else {
                Issue.record("expected unreachable, got \(error)")
                return
            }
        }
    }

    @Test("a 200 we can't read is unreachable, not a verdict")
    func unreadableSuccess() async {
        let transport = MockTransport { _, _ in (200, Data("{\"surprise\":true}".utf8)) }
        let client = PolarLicenseClient(config: Fixture.config(), transport: transport)
        do {
            _ = try await client.validate(key: Fixture.key, activationID: nil, benefitID: nil)
            Issue.record("expected a throw")
        } catch {
            guard case .unreachable = error else {
                Issue.record("expected unreachable, got \(error)")
                return
            }
        }
    }

    @Test("Polar timestamps parse with microseconds, seconds and offsets", arguments: [
        ("2026-01-01T00:00:00.000000Z", 1_767_225_600.0),
        ("2026-01-01T00:00:00Z", 1_767_225_600.0),
        ("2026-01-01T00:00:00.5Z", 1_767_225_600.5),
        ("2026-01-01T03:00:00+03:00", 1_767_225_600.0),
        ("2026-01-01T03:30:00.250000+0330", 1_767_225_600.25),
        ("2025-12-31T21:00:00-03:00", 1_767_225_600.0),
    ])
    func dates(text: String, expected: Double) throws {
        let date = try #require(PolarDate.parse(text))
        #expect(abs(date.timeIntervalSince1970 - expected) < 0.000_5)
    }

    @Test("bad timestamps are refused", arguments: ["", "2026-01-01", "2026-01-01T00:00:00Q", "nope"])
    func badDates(text: String) {
        #expect(PolarDate.parse(text) == nil)
    }
}
