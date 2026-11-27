import MapKit
import SwiftUI

struct NavigationControls: View {
    @Environment(Hub.self) private var hub

    var body: some View {
        @Bindable var model = hub.navigation
        if model.active {
            Section("Route nach \(model.destinationName ?? "Ziel")") {
                if let step = model.currentStep {
                    Label(step.instructions, systemImage: NavigationModel.symbol(for: step.instructions))
                }
                LabeledContent("Verbleibend", value: NavigationModel.format(model.remaining))
                if let arrival = model.arrival {
                    LabeledContent("Ankunft", value: arrival.formatted(date: .omitted, time: .shortened))
                }
                HStack {
                    Button("Zurück") { model.skipStep(-1) }
                    Spacer()
                    Button("Weiter") { model.skipStep(1) }
                }
                .buttonStyle(.borderless)
                Toggle("Ansagen", isOn: $model.announce)
                Button("Hinweis wiederholen") { model.repeatAnnouncement() }
                Button("Navigation beenden", role: .destructive) { model.endRoute() }
            }
        } else {
            Section {
                Picker("Fortbewegung", selection: $model.transport) {
                    ForEach(NavigationModel.Transport.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                HStack {
                    TextField("Ziel suchen", text: $model.query)
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                        .onSubmit { Task { await model.search() } }
                    if model.busy { ProgressView() }
                }
                Toggle("Abbiegehinweise ansagen", isOn: $model.announce)
                Toggle("Kompass in der Brille", isOn: $model.showCompass)
            } footer: {
                if let error = model.errorText {
                    Text(error).foregroundStyle(.red)
                } else {
                    Text("Für Bus und Bahn öffnet ein langer Druck auf einen Treffer Apple Karten.")
                }
            }
            if !model.results.isEmpty {
                Section("Treffer") {
                    ForEach(model.results, id: \.self) { item in
                        Button {
                            Task { await model.route(to: item) }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(item.name ?? "Ort")
                                if let address = item.address?.shortAddress {
                                    Text(address).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .contextMenu {
                            Button { model.openTransitInMaps(item) } label: {
                                Label("Mit Bus & Bahn in Karten", systemImage: "tram.fill")
                            }
                        }
                    }
                }
            }
        }
        Color.clear
            .frame(height: 0)
            .listRowBackground(Color.clear)
            .onAppear { model.requestLocation() }
    }
}

struct NavigationGlasses: View {
    let model: NavigationModel

    var body: some View {
        if let step = model.currentStep {
            VStack(spacing: 0) {
                HStack(spacing: 50) {
                    Image(systemName: NavigationModel.symbol(for: step.instructions))
                        .font(.system(size: 200, weight: .bold))
                        .foregroundStyle(.cyan)
                        .frame(width: 260)
                    VStack(alignment: .leading, spacing: 16) {
                        Text(NavigationModel.format(model.distanceToStep))
                            .font(.system(size: 96, weight: .bold).monospacedDigit())
                        Text(step.instructions)
                            .font(.system(size: 46, weight: .medium))
                            .lineLimit(3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 80)
                .frame(maxHeight: .infinity)
                HStack {
                    Label(NavigationModel.format(model.remaining), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    Spacer()
                    if let arrival = model.arrival {
                        Label(arrival.formatted(date: .omitted, time: .shortened), systemImage: "clock")
                    }
                    Spacer()
                    Label("\(Int(model.speedKmh)) km/h", systemImage: "speedometer")
                }
                .font(.system(size: 38, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.75))
                .padding(.horizontal, 80)
                .padding(.bottom, 50)
            }
            .foregroundStyle(.white)
        } else if model.showCompass, let heading = model.heading {
            VStack(spacing: 24) {
                Image(systemName: "location.north.fill")
                    .font(.system(size: 160, weight: .bold))
                    .foregroundStyle(.cyan)
                    .rotationEffect(.degrees(-heading))
                    .animation(.easeOut(duration: 0.3), value: heading)
                Text("\(NavigationModel.cardinal(heading))  \(Int(heading))°")
                    .font(.system(size: 80, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                if model.speedKmh >= 2 {
                    Label("\(Int(model.speedKmh)) km/h", systemImage: "speedometer")
                        .font(.system(size: 40, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 16) {
                Image(systemName: "location.north.line").font(.system(size: 90))
                Text("Ziel am iPhone eingeben").font(.system(size: 40, weight: .medium))
            }
            .foregroundStyle(.gray)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
