//
//  LocationManager.swift
//  Power Core
//
//  Foreground-only, ride-only GPS distance measurement. Never requests
//  "Always" authorization, never runs outside an active ride, and only
//  runs at all when the parent has enabled Share Location in Guardian
//  settings (see ContentView's wiring). Publishes incremental distance —
//  callers add each delta to whatever total they're tracking, rather than
//  this class owning a running total itself.
//

import Foundation
import CoreLocation
import Combine

@MainActor
final class LocationManager: NSObject, ObservableObject {
    @Published private(set) var isActivelyTracking = false
    @Published private(set) var authorizationDenied = false

    /// Each element is a validated incremental distance in kilometers since
    /// the previous fix — an event to add, not a state to re-render from.
    var distanceDeltaPublisher: AnyPublisher<Double, Never> {
        distanceDeltaSubject.eraseToAnyPublisher()
    }

    private let distanceDeltaSubject = PassthroughSubject<Double, Never>()
    private let manager = CLLocationManager()
    private var lastLocation: CLLocation?
    private var wantsTracking = false

    override init() {
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5 // meters -- avoid noise-driven micro-updates
        manager.delegate = self
    }

    func startTracking() {
        wantsTracking = true
        lastLocation = nil
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            beginUpdating()
        case .denied, .restricted:
            authorizationDenied = true
        @unknown default:
            break
        }
    }

    func stopTracking() {
        wantsTracking = false
        manager.stopUpdatingLocation()
        isActivelyTracking = false
        lastLocation = nil
    }

    private func beginUpdating() {
        authorizationDenied = false
        manager.startUpdatingLocation()
        isActivelyTracking = true
    }
}

extension LocationManager: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard wantsTracking else { return }
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways:
                beginUpdating()
            case .denied, .restricted:
                authorizationDenied = true
                isActivelyTracking = false
            case .notDetermined:
                break
            @unknown default:
                break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            for location in locations {
                defer { lastLocation = location }

                guard location.horizontalAccuracy >= 0, location.horizontalAccuracy < 50 else { continue }
                guard let previous = lastLocation else { continue }

                let deltaMeters = location.distance(from: previous)
                // Ignore GPS jitter while stationary/slow-moving -- a few
                // meters of noise between fixes shouldn't accumulate into
                // fake distance.
                guard deltaMeters > 3 else { continue }
                distanceDeltaSubject.send(deltaMeters / 1000.0)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Transient GPS errors (signal loss, etc.) aren't fatal to the ride --
        // just skip this fix and wait for the next one.
    }
}
