import CoreLocation
import Foundation

enum SecurityHelper {
    /// Kept so AppDelegate launch path stays unchanged.
    static func startMonitoring() {}

    /// iOS VPN detection is disabled. Private Relay, Limit IP Address Tracking,
    /// and system utun tunnels were blocking punch even when no VPN was installed.
    static func isVpnActive() -> Bool {
        return false
    }

    /// Fake / simulated GPS (Android Location.isMock equivalent on iOS).
    static func isMockLocation(_ loc: CLLocation) -> Bool {
        if #available(iOS 15.0, *) {
            if let info = loc.sourceInformation {
                if info.isSimulatedBySoftware { return true }
                if info.isProducedByAccessory { return true }
            }
        }
        return false
    }

    /// Mid-session auto punch-out: Fake GPS (simulated) OR VPN active.
    static func shouldAutoPunchOutForSecurity(lastLocation: CLLocation?) -> Bool {
        if let loc = lastLocation, isMockLocation(loc) { return true }
        return isVpnActive()
    }

    /// "fake_gps" or "vpn" for security-punch-out API.
    static func autoPunchOutReason(lastLocation: CLLocation?) -> String {
        if let loc = lastLocation, isMockLocation(loc) { return "fake_gps" }
        if isVpnActive() { return "vpn" }
        return "fake_gps"
    }

    /// True when Fake GPS should force auto punch-out during an open session.
    static func shouldAutoPunchOutForFakeGps(lastLocation: CLLocation?) -> Bool {
        shouldAutoPunchOutForSecurity(lastLocation: lastLocation)
    }

    /// Throws if VPN or Fake GPS should block punch-in / punch-out (Android assertSecureForPunch).
    static func assertSecureForPunch(lastLocation: CLLocation?) throws {
        guard let loc = lastLocation else {
            throw securityError(
                "Could not verify GPS location. Turn on Location and try again."
            )
        }
        let vpn = isVpnActive()
        let mock = isMockLocation(loc)
        reportPunchEvidence(location: loc, vpn: vpn, mock: mock)

        if mock {
            TrackingApi.postSecurityEvent(
                type: "mock_gps",
                action: "blocked",
                detail: "Punch blocked: Fake GPS / simulated location",
                lat: loc.coordinate.latitude,
                lng: loc.coordinate.longitude
            )
            throw securityError(
                "Punch blocked: Fake GPS / mock location detected. Turn it off completely, then try again."
            )
        }
        if vpn {
            TrackingApi.postSecurityEvent(
                type: "vpn",
                action: "blocked",
                detail: "Punch blocked: VPN on device",
                lat: loc.coordinate.latitude,
                lng: loc.coordinate.longitude
            )
            throw securityError(
                "Punch blocked: VPN detected. Turn off VPN, then try again."
            )
        }
    }

    /// JSON for WebView NativeAppBridge / dashboard assertNativeSecureForPunch.
    static func securityStatusJSON(lastLocation: CLLocation? = nil) -> String {
        let vpn = isVpnActive()
        let mock = lastLocation.map { isMockLocation($0) } ?? false
        var detail = ""
        if vpn { detail = "VPN connected on device" }
        if mock {
            detail = detail.isEmpty
                ? "Fake GPS / simulated location"
                : detail + " · Fake GPS / simulated location"
        }
        let obj: [String: Any] = [
            "vpn": vpn,
            "vpnActive": vpn,
            "spoofApp": mock,
            "spoofPackage": mock ? "simulated_location" : "",
            "vpnPackage": vpn ? "ios_vpn_tunnel" : "",
            "mockLikely": mock,
            "detail": detail,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: obj),
           let s = String(data: data, encoding: .utf8) {
            return s
        }
        return "{\"vpn\":false,\"vpnActive\":false,\"spoofApp\":false,\"spoofPackage\":\"\",\"vpnPackage\":\"\",\"mockLikely\":false,\"detail\":\"\"}"
    }

    // MARK: - Private

    private static func securityError(_ message: String) -> NSError {
        NSError(
            domain: "SecurityHelper",
            code: 403,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }

    private static func reportPunchEvidence(location: CLLocation, vpn: Bool, mock: Bool) {
        guard vpn || mock else { return }
        var apps: [String] = []
        if vpn { apps.append("VPN connected on device") }
        if mock { apps.append("Fake GPS / simulated location on GPS fix") }
        let detail =
            "Apps at native punch-in: \(apps.joined(separator: "; ")). Confirmed device evidence — third-party app(s) on phone when using native app."
        TrackingApi.postSecurityEvent(
            type: "punch_evidence",
            action: "punch_evidence",
            detail: detail,
            lat: location.coordinate.latitude,
            lng: location.coordinate.longitude
        )
    }
}
