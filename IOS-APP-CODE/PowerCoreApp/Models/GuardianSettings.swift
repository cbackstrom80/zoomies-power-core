import Foundation

struct GuardianSettings: Codable {
    var crashAlertsEnabled = true
    var locationSharingEnabled = false
    var nightVisibilityEnabled = true
    var safeZoneEnabled = false
    var emergencyContact = ""
    var safeZoneName = "Home Zone"
    var parentPIN = ""
}
