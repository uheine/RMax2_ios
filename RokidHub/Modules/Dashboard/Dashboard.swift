import CoreLocation
import EventKit
import MediaPlayer
import SwiftUI
import UIKit

/// Ruhige Info-Anzeige: Uhrzeit, Wetter, nächster Termin, Akku, laufender Titel.
@MainActor
@Observable
final class DashboardModel: NSObject, CLLocationManagerDelegate {
    var showSeconds = Stored.bool("dash.seconds", false) { didSet { Stored.set(showSeconds, "dash.seconds") } }
    var showWeather = Stored.bool("dash.weather", true) { didSet { Stored.set(showWeather, "dash.weather") } }
    var showCalendar = Stored.bool("dash.calendar", true) { didSet { Stored.set(showCalendar, "dash.calendar") } }
    var showMusic = Stored.bool("dash.music", true) { didSet { Stored.set(showMusic, "dash.music") } }

    private(set) var temperature: Double?
    private(set) var weatherSymbol = "cloud"
    private(set) var weatherText: String?
    private(set) var nextEventTitle: String?
    private(set) var nextEventStart: Date?
    private(set) var battery: Float = -1
    private(set) var charging = false
    private(set) var nowPlaying: String?
    private(set) var errorText: String?

    private let locationManager = CLLocationManager()
    private let events = EKEventStore()
    private var refresher: Task<Void, Never>?
    private var location: CLLocation?

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func start() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        locationManager.requestWhenInUseAuthorization()
        locationManager.requestLocation()
        refresher?.cancel()
        refresher = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    func stop() {
        refresher?.cancel()
        refresher = nil
    }

    func refresh() async {
        battery = UIDevice.current.batteryLevel
        charging = [.charging, .full].contains(UIDevice.current.batteryState)
        if showMusic { await loadNowPlaying() }
        if showCalendar { await loadNextEvent() }
        if showWeather, let location { await loadWeather(at: location) }
    }

    // MARK: Musik

    private func loadNowPlaying() async {
        if MPMediaLibrary.authorizationStatus() == .notDetermined {
            _ = await withCheckedContinuation { cont in MPMediaLibrary.requestAuthorization { cont.resume(returning: $0) } }
        }
        guard MPMediaLibrary.authorizationStatus() == .authorized,
              let item = MPMusicPlayerController.systemMusicPlayer.nowPlayingItem,
              MPMusicPlayerController.systemMusicPlayer.playbackState == .playing,
              let title = item.title else {
            nowPlaying = nil
            return
        }
        nowPlaying = [title, item.artist].compactMap { $0 }.joined(separator: " – ")
    }

    // MARK: Kalender

    private func loadNextEvent() async {
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            _ = try? await events.requestFullAccessToEvents()
        }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return }
        let now = Date()
        let predicate = events.predicateForEvents(withStart: now, end: now.addingTimeInterval(36 * 3600), calendars: nil)
        let next = events.events(matching: predicate)
            .filter { !$0.isAllDay && $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
            .first
        nextEventTitle = next?.title
        nextEventStart = next?.startDate
    }

    // MARK: Wetter (Open-Meteo, ohne Konto; Position auf ~1 km gerundet)

    private struct WeatherResponse: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double
            let weather_code: Int
        }
        let current: Current
    }

    private func loadWeather(at location: CLLocation) async {
        let lat = (location.coordinate.latitude * 100).rounded() / 100
        let lon = (location.coordinate.longitude * 100).rounded() / 100
        guard let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=temperature_2m,weather_code") else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let response = try JSONDecoder().decode(WeatherResponse.self, from: data)
            temperature = response.current.temperature_2m
            (weatherSymbol, weatherText) = Self.describe(response.current.weather_code)
            errorText = nil
        } catch {
            errorText = "Wetter nicht verfügbar."
        }
    }

    private static func describe(_ code: Int) -> (String, String) {
        switch code {
        case 0: ("sun.max.fill", "Klar")
        case 1, 2: ("cloud.sun.fill", "Leicht bewölkt")
        case 3: ("cloud.fill", "Bedeckt")
        case 45, 48: ("cloud.fog.fill", "Nebel")
        case 51...57: ("cloud.drizzle.fill", "Nieselregen")
        case 61...67, 80...82: ("cloud.rain.fill", "Regen")
        case 71...77, 85, 86: ("cloud.snow.fill", "Schnee")
        case 95...99: ("cloud.bolt.rain.fill", "Gewitter")
        default: ("cloud", "")
        }
    }

    // MARK: CLLocationManagerDelegate

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in
            let first = self.location == nil
            self.location = last
            if first, self.showWeather { await self.loadWeather(at: last) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

struct DashboardControls: View {
    @Environment(Hub.self) private var hub

    var body: some View {
        @Bindable var model = hub.dashboard
        Section {
            Toggle("Sekunden anzeigen", isOn: $model.showSeconds)
            Toggle("Wetter", isOn: $model.showWeather)
            Toggle("Nächster Termin", isOn: $model.showCalendar)
            Toggle("Laufende Musik", isOn: $model.showMusic)
            Button("Jetzt aktualisieren") { Task { await model.refresh() } }
        } footer: {
            Text(model.errorText ?? "Wetterdaten kommen von Open-Meteo (nur ungefährer Standort). Musik zeigt, was in der Musik-App läuft.")
        }
    }
}

struct DashboardGlasses: View {
    let model: DashboardModel

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            TimelineView(.periodic(from: .now, by: model.showSeconds ? 1 : 15)) { context in
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.date, format: .dateTime.hour().minute().second(model.showSeconds ? .twoDigits : .omitted))
                        .font(.system(size: 160, weight: .thin).monospacedDigit())
                    Text(context.date, format: .dateTime.weekday(.wide).day().month(.wide))
                        .font(.system(size: 40, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            HStack(alignment: .top, spacing: 60) {
                if model.showWeather, let temperature = model.temperature {
                    Label("\(Int(temperature.rounded()))°  \(model.weatherText ?? "")", systemImage: model.weatherSymbol)
                        .symbolRenderingMode(.multicolor)
                }
                if model.battery >= 0 {
                    Label("\(Int(model.battery * 100)) %", systemImage: model.charging ? "battery.100.bolt" : "battery.75")
                }
            }
            .font(.system(size: 42, weight: .semibold))
            if model.showCalendar, let title = model.nextEventTitle, let start = model.nextEventStart {
                Label {
                    Text("\(start.formatted(date: .omitted, time: .shortened))  \(title)").lineLimit(1)
                } icon: {
                    Image(systemName: "calendar")
                }
                .font(.system(size: 40, weight: .medium))
            }
            if model.showMusic, let song = model.nowPlaying {
                Label(song, systemImage: "music.note")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 90)
    }
}
