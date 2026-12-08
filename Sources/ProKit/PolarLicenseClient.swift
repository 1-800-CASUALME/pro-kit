import Foundation

/// What ProKit keeps from a good Polar response.
public struct LicenseKeyInfo: Sendable, Codable, Equatable {
    /// The licence key record's id.
    public var id: String
    /// The benefit the key belongs to.
    public var benefitID: String
    public var customerID: String?
    /// Polar's masked form of the key, safe to show.
    public var displayKey: String?
    /// Macs allowed for this key, as Polar enforces it.
    public var limitActivations: Int?
    /// Set by Polar for one-time keys whose benefit has Expires turned on. Usually `nil`.
    public var expiresAt: Date?
    /// How the key was granted, when Polar says so (API 2027-01 and later). Otherwise `nil`
    /// and ProKit falls back to the plan in `ProBenefit`.
    public var plan: ProPlan?
    /// When a cancelled subscription ends, if Polar sent it.
    public var subscriptionEndsAt: Date?
    /// When a running subscription renews, if Polar sent it.
    public var renewsAt: Date?
    /// The activation this response matched or created.
    public var activationID: String?

    public init(
        id: String,
        benefitID: String,
        customerID: String? = nil,
        displayKey: String? = nil,
        limitActivations: Int? = nil,
        expiresAt: Date? = nil,
        plan: ProPlan? = nil,
        subscriptionEndsAt: Date? = nil,
        renewsAt: Date? = nil,
        activationID: String? = nil
    ) {
        self.id = id
        self.benefitID = benefitID
        self.customerID = customerID
        self.displayKey = displayKey
        self.limitActivations = limitActivations
        self.expiresAt = expiresAt
        self.plan = plan
        self.subscriptionEndsAt = subscriptionEndsAt
        self.renewsAt = renewsAt
        self.activationID = activationID
    }

    enum CodingKeys: String, CodingKey {
        case id, benefitID, customerID, displayKey, limitActivations, expiresAt, plan
        case subscriptionEndsAt, renewsAt, activationID
    }

    /// Tolerant on purpose: a plan value this version doesn't know reads as `nil`.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        benefitID = try container.decode(String.self, forKey: .benefitID)
        customerID = try? container.decodeIfPresent(String.self, forKey: .customerID)
        displayKey = try? container.decodeIfPresent(String.self, forKey: .displayKey)
        limitActivations = try? container.decodeIfPresent(Int.self, forKey: .limitActivations)
        expiresAt = try? container.decodeIfPresent(Date.self, forKey: .expiresAt)
        plan = try? container.decodeIfPresent(ProPlan.self, forKey: .plan)
        subscriptionEndsAt = try? container.decodeIfPresent(Date.self, forKey: .subscriptionEndsAt)
        renewsAt = try? container.decodeIfPresent(Date.self, forKey: .renewsAt)
        activationID = try? container.decodeIfPresent(String.self, forKey: .activationID)
    }
}

/// How a Polar call failed, sorted by what the app should do about it.
public enum PolarError: Error, Sendable, Equatable {
    /// 404 `ResourceNotFound`: unknown key, revoked, disabled or expired key, or this Mac's
    /// activation is gone. Polar says: treat as no access, don't retry.
    case notFound(detail: String)
    /// 403 `NotPermitted` from activate: activation limit reached, or the key is revoked,
    /// disabled or expired, or the benefit has no activation limit.
    case notPermitted(detail: String)
    /// 400 or 422: Polar refused the request itself.
    case rejected(status: Int, detail: String)
    /// No answer we can trust: offline, timeout, 5xx, 429, or a response we couldn't read.
    /// Never a reason to lock anyone out.
    case unreachable(String)
}

/// Polar's public, customer-facing licence-key endpoints. They take no token and accept only
/// the key itself, so they are safe to call from an app you ship.
///
/// `POST /v1/customer-portal/license-keys/activate`, `/validate` and `/deactivate`.
public struct PolarLicenseClient: Sendable {
    public let config: ProConfig
    private let transport: any HTTPTransport

    public init(config: ProConfig, transport: any HTTPTransport = URLSessionTransport()) {
        self.config = config
        self.transport = transport
    }

    /// Activates this Mac. Returns the key info with `activationID` set.
    public func activate(key: String, label: String, meta: [String: String]) async throws(PolarError) -> LicenseKeyInfo {
        let body = ActivateBody(
            key: key,
            organizationID: config.organizationID,
            label: label,
            meta: meta.filter { !$0.key.isEmpty && !$0.value.isEmpty }
        )
        let data = try await post("activate", body: body)
        let created: ActivationCreatedDTO = try decode(data)
        var info = created.licenseKey.info
        info.activationID = created.id
        return info
    }

    /// Validates the key for this Mac's activation. A return means the key is valid right now.
    public func validate(key: String, activationID: String?, benefitID: String?) async throws(PolarError) -> LicenseKeyInfo {
        let body = ValidateBody(
            key: key,
            organizationID: config.organizationID,
            activationID: activationID,
            benefitID: benefitID
        )
        let data = try await post("validate", body: body)
        let dto: LicenseKeyDTO = try decode(data)
        // Polar answers 404 for a key that isn't granted. Should a 200 ever carry another
        // status, treat it as the same final answer.
        if let status = dto.status, status != "granted" {
            throw .notFound(detail: "License key status is \(status).")
        }
        var info = dto.info
        info.activationID = dto.activation?.id ?? activationID
        return info
    }

    /// Frees this Mac's activation slot.
    public func deactivate(key: String, activationID: String) async throws(PolarError) {
        let body = DeactivateBody(key: key, organizationID: config.organizationID, activationID: activationID)
        _ = try await post("deactivate", body: body)
    }

    // MARK: - Plumbing

    func request(_ action: String, body: some Encodable) throws(PolarError) -> URLRequest {
        let url = config.apiBaseURL.appending(path: "v1/customer-portal/license-keys/\(action)")
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("ProKit/\(ProKit.version)", forHTTPHeaderField: "User-Agent")
        if let version = config.apiVersion, !version.isEmpty {
            request.setValue(version, forHTTPHeaderField: "Polar-Version")
        }
        do {
            request.httpBody = try JSONEncoder().encode(body)
        } catch {
            throw .rejected(status: 0, detail: "Could not encode the request.")
        }
        return request
    }

    private func post(_ action: String, body: some Encodable) async throws(PolarError) -> Data {
        let request = try request(action, body: body)
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            throw .unreachable(error.localizedDescription)
        }
        let status = response.statusCode
        if (200..<300).contains(status) {
            return data
        }
        let problem = try? JSONDecoder().decode(ErrorDTO.self, from: data)
        let detail = problem?.detail ?? ""
        switch (status, problem?.error) {
        case (404, "ResourceNotFound"):
            throw .notFound(detail: detail)
        case (403, "NotPermitted"):
            throw .notPermitted(detail: detail)
        case (400, _), (422, _):
            throw .rejected(status: status, detail: detail)
        default:
            // An unknown API version also answers 404, without Polar's error body. That is a
            // problem on our side, not a reason to lock the user out.
            throw .unreachable(detail.isEmpty ? "HTTP \(status)" : "HTTP \(status): \(detail)")
        }
    }

    private func decode<T: Decodable>(_ data: Data) throws(PolarError) -> T {
        do {
            return try PolarJSON.decoder.decode(T.self, from: data)
        } catch {
            throw .unreachable("Unreadable response: \(error)")
        }
    }
}

public enum ProKit {
    public static let version = "0.1.0"
}

// MARK: - Wire format

struct ActivateBody: Encodable {
    let key: String
    let organizationID: String
    let label: String
    let meta: [String: String]

    enum CodingKeys: String, CodingKey {
        case key, label, meta
        case organizationID = "organization_id"
    }
}

struct ValidateBody: Encodable {
    let key: String
    let organizationID: String
    let activationID: String?
    let benefitID: String?

    enum CodingKeys: String, CodingKey {
        case key
        case organizationID = "organization_id"
        case activationID = "activation_id"
        case benefitID = "benefit_id"
    }
}

struct DeactivateBody: Encodable {
    let key: String
    let organizationID: String
    let activationID: String

    enum CodingKeys: String, CodingKey {
        case key
        case organizationID = "organization_id"
        case activationID = "activation_id"
    }
}

/// Only the fields ProKit uses, all optional but two, so additive API changes never break a
/// shipped app.
struct LicenseKeyDTO: Decodable {
    let id: String
    let benefitId: String
    let status: String?
    let customerId: String?
    let displayKey: String?
    let limitActivations: Int?
    let expiresAt: Date?
    let subscriptionId: String?
    let orderId: String?
    let subscription: SubscriptionDTO?
    let activation: ActivationDTO?

    struct SubscriptionDTO: Decodable {
        let currentPeriodEnd: Date?
        let cancelAtPeriodEnd: Bool?
        let endsAt: Date?
    }

    struct ActivationDTO: Decodable {
        let id: String
    }

    var info: LicenseKeyInfo {
        let plan: ProPlan?
        if subscriptionId != nil || subscription != nil {
            plan = .subscription
        } else if orderId != nil {
            plan = .oneTime
        } else {
            plan = nil
        }
        let cancelling = subscription?.cancelAtPeriodEnd ?? false
        return LicenseKeyInfo(
            id: id,
            benefitID: benefitId,
            customerID: customerId,
            displayKey: displayKey,
            limitActivations: limitActivations,
            expiresAt: expiresAt,
            plan: plan,
            subscriptionEndsAt: subscription?.endsAt ?? (cancelling ? subscription?.currentPeriodEnd : nil),
            renewsAt: cancelling ? nil : subscription?.currentPeriodEnd,
            activationID: nil
        )
    }
}

struct ActivationCreatedDTO: Decodable {
    let id: String
    let licenseKey: LicenseKeyDTO
}

struct ErrorDTO: Decodable {
    let error: String?
    let detail: String?

    enum CodingKeys: String, CodingKey { case error, detail }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        error = try? container.decode(String.self, forKey: .error)
        // 422 sends `detail` as a list of validation errors; only a string is useful here.
        detail = try? container.decode(String.self, forKey: .detail)
    }
}

enum PolarJSON {
    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = PolarDate.parse(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Bad date: \(text)")
            }
            return date
        }
        return decoder
    }
}

/// Parses Polar's RFC 3339 timestamps, which carry microseconds
/// (`2026-01-01T00:00:00.000000Z`), and also plain seconds and `+hh:mm` offsets.
enum PolarDate {
    static func parse(_ text: String) -> Date? {
        let scalars = Array(text.utf8)
        func number(_ start: Int, _ length: Int) -> Int? {
            guard start + length <= scalars.count else { return nil }
            var value = 0
            for byte in scalars[start..<start + length] {
                guard byte >= 48, byte <= 57 else { return nil }
                value = value * 10 + Int(byte - 48)
            }
            return value
        }
        guard scalars.count >= 19,
              let year = number(0, 4), scalars[4] == 45,
              let month = number(5, 2), scalars[7] == 45,
              let day = number(8, 2), scalars[10] == 84 || scalars[10] == 116 || scalars[10] == 32,
              let hour = number(11, 2), scalars[13] == 58,
              let minute = number(14, 2), scalars[16] == 58,
              let second = number(17, 2)
        else { return nil }

        var index = 19
        var fraction = 0.0
        if index < scalars.count, scalars[index] == 46 {
            index += 1
            var scale = 0.1
            while index < scalars.count, scalars[index] >= 48, scalars[index] <= 57 {
                fraction += Double(scalars[index] - 48) * scale
                scale /= 10
                index += 1
            }
        }

        var offset = 0
        if index < scalars.count {
            switch scalars[index] {
            case 90, 122: // Z z
                index += 1
            case 43, 45: // + -
                let sign = scalars[index] == 43 ? 1 : -1
                guard let hours = number(index + 1, 2) else { return nil }
                var cursor = index + 3
                if cursor < scalars.count, scalars[cursor] == 58 { cursor += 1 }
                let minutes = number(cursor, 2) ?? 0
                offset = sign * (hours * 3_600 + minutes * 60)
                index = cursor + (cursor < scalars.count ? 2 : 0)
            default:
                return nil
            }
        }
        guard index >= scalars.count else { return nil }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        guard let base = calendar.date(from: components) else { return nil }
        return base.addingTimeInterval(fraction - Double(offset))
    }
}
