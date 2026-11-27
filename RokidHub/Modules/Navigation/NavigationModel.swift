import CoreLocation
import MapKit
import SwiftUI

/// Abbiegehinweise im Sichtfeld: Ziel suchen, Route berechnen, Schritt für Schritt führen.
@MainActor
@Observable
final class NavigationModel: NSObject, CLLocationManagerDelegate {
    enum Transport: String, CaseIterable, Identifiable {
        case walking = "Zu Fuß", cycling = "Rad", automobile = "Auto"
        var id: String { rawValue }
        var mk: MKDirectionsTransportType {
            switch self {
            case .walking: .walking
            case .cycling: .cycling
            case .automobile: .automobile
            }
        }
        /// Ab welcher Entfernung der nächste Hinweis vorab angesagt wird.
        var announceDistance: CLLocationDistance {
            switch self {
            case .walking: 40
            case .cycling: 100
            case .automobile: 300
            }
        }
    }

    var query = ""
    var transport = Stored.value("nav.transport", Transport.walking) { didSet { Stored.set(transport, "nav.transport") } }
    /// Abbiegehinweise vorlesen.
    var announce = Stored.bool("nav.announce", true) { didSet { Stored.set(announce, "nav.announce") } }
    /// Kompass in der Brille, solange keine Route aktiv ist.
    var showCompass = Stored.bool("nav.compass", true) { didSet { Stored.set(showCompass, "nav.compass") } }
    private(set) var heading: CLLocationDirection?
    private(set) var results: [MKMapItem] = []
    private(set) var destinationName: String?
    private(set) var steps: [MKRoute.Step] = []
    private(set) var stepIndex = 0
    private(set) var distanceToStep: CLLocationDistance = 0
    private(set) var remaining: CLLocationDistance = 0
    private(set) var arrival: Date?
    private(set) var speedKmh: Double = 0
    private(set) var busy = false
    private(set) var errorText: String?
    private(set) var location: CLLocation?

    private let manager = CLLocationManager()
    private var expectedTravelTime: TimeInterval = 0
    private var announcedNear: Int?

    var active: Bool { !steps.isEmpty }
    var currentStep: MKRoute.Step? { steps.indices.contains(stepIndex) ? steps[stepIndex] : nil }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .otherNavigation
    }

    func requestLocation() {
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
        if CLLocationManager.headingAvailable() { manager.startUpdatingHeading() }
    }

    func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        requestLocation()
        busy = true
        defer { busy = false }
        errorText = nil
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        if let location {
            request.region = MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 50_000, longitudinalMeters: 50_000)
        }
        do {
            results = try await MKLocalSearch(request: request).start().mapItems
            if results.isEmpty { errorText = "Nichts gefunden." }
        } catch {
            errorText = "Suche fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    func route(to item: MKMapItem) async {
        busy = true
        defer { busy = false }
        errorText = nil
        let request = MKDirections.Request()
        request.source = MKMapItem.forCurrentLocation()
        request.destination = item
        request.transportType = transport.mk
        do {
            guard let route = try await MKDirections(request: request).calculate().routes.first else {
                errorText = "Keine Route gefunden."
                return
            }
            steps = route.steps.filter { !$0.instructions.isEmpty }
            stepIndex = 0
            expectedTravelTime = route.expectedTravelTime
            remaining = route.distance
            arrival = Date().addingTimeInterval(route.expectedTravelTime)
            destinationName = item.name
            results = []
            announcedNear = nil
            if let location { update(with: location) }
            if announce, let first = currentStep { Speaker.shared.say(first.instructions) }
        } catch {
            errorText = "Route fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    func endRoute() {
        steps = []
        destinationName = nil
        arrival = nil
    }

    func skipStep(_ delta: Int) {
        guard active else { return }
        stepIndex = max(0, min(steps.count - 1, stepIndex + delta))
        if let location { update(with: location) }
        repeatAnnouncement()
    }

    /// Aktuellen Hinweis (nochmal) ansagen.
    func repeatAnnouncement() {
        guard let step = currentStep else { return }
        Speaker.shared.say("In \(Self.spoken(distanceToStep)): \(step.instructions)")
    }

    /// Öffentliche Verkehrsmittel führt Apple Karten selbst (MapKit liefert dafür keine Einzelschritte).
    func openTransitInMaps(_ item: MKMapItem) {
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeTransit])
    }

    private func update(with location: CLLocation) {
        self.location = location
        speedKmh = max(0, location.speed) * 3.6
        guard active, let step = currentStep else { return }
        distanceToStep = location.distance(from: Self.endPoint(of: step))
        // Schritt erreicht → nächster Hinweis
        if distanceToStep < 20, stepIndex < steps.count - 1 {
            stepIndex += 1
            distanceToStep = location.distance(from: Self.endPoint(of: steps[stepIndex]))
            announcedNear = nil
            if announce { Speaker.shared.say(steps[stepIndex].instructions) }
        } else if announce, announcedNear != stepIndex, distanceToStep < transport.announceDistance, distanceToStep > 25 {
            announcedNear = stepIndex
            Speaker.shared.say("In \(Self.spoken(distanceToStep)): \(step.instructions)")
        }
        let later = steps.dropFirst(stepIndex + 1).reduce(0) { $0 + $1.distance }
        remaining = distanceToStep + later
        let pace = location.speed > 0.5 ? location.speed : (expectedTravelTime > 0 ? steps.reduce(0) { $0 + $1.distance } / expectedTravelTime : 1.4)
        arrival = Date().addingTimeInterval(remaining / max(pace, 0.5))
    }

    private static func endPoint(of step: MKRoute.Step) -> CLLocation {
        let count = step.polyline.pointCount
        var coord = CLLocationCoordinate2D()
        if count > 0 { step.polyline.getCoordinates(&coord, range: NSRange(location: count - 1, length: 1)) }
        return CLLocation(latitude: coord.latitude, longitude: coord.longitude)
    }

    // MARK: CLLocationManagerDelegate

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in self.update(with: last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let value = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        Task { @MainActor in self.heading = value }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let text = error.localizedDescription
        Task { @MainActor in self.errorText = "Standort: \(text)" }
    }

    // MARK: Anzeige-Helfer

    static func format(_ meters: CLLocationDistance) -> String {
        if meters < 1000 { return "\(Int((meters / 10).rounded()) * 10) m" }
        return String(format: "%.1f km", meters / 1000)
    }

    static func spoken(_ meters: CLLocationDistance) -> String {
        meters < 1000 ? "\(Int((meters / 10).rounded()) * 10) Metern" : String(format: "%.1f Kilometern", meters / 1000)
    }

    static func cardinal(_ degrees: CLLocationDirection) -> String {
        let names = ["N", "NO", "O", "SO", "S", "SW", "W", "NW"]
        return names[Int((degrees / 45).rounded()) % 8]
    }

    static func symbol(for instruction: String) -> String {
        let t = instruction.lowercased()
        if t.contains("ziel") || t.contains("destination") || t.contains("arrive") { return "flag.checkered" }
        if t.contains("kreisverkehr") || t.contains("roundabout") { return "arrow.triangle.turn.up.right.circle" }
        if t.contains("wenden") || t.contains("u-turn") { return "arrow.uturn.down" }
        if t.contains("leicht links") || t.contains("slight left") || t.contains("links halten") || t.contains("keep left") {
            return "arrow.up.left"
        }
        if t.contains("leicht rechts") || t.contains("slight right") || t.contains("rechts halten") || t.contains("keep right") {
            return "arrow.up.right"
        }
        if t.contains("links") || t.contains("left") { return "arrow.turn.up.left" }
        if t.contains("rechts") || t.contains("right") { return "arrow.turn.up.right" }
        return "arrow.up"
    }
}
