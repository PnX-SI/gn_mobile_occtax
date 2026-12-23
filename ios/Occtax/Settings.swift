import SwiftUI
import UniformTypeIdentifiers

struct Settings: View {
    var mapOnly = false
    @EnvironmentObject var model: Workspace
    @Environment(\.dismiss) var dismiss
    @State private var importing = false
    @State private var loading = false
    func pref<T>(_ key: WritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(
            get: { model.preferences[keyPath: key] },
            set: { value in
                var p = model.preferences
                p[keyPath: key] = value
                model.setPreferences(p)
            })
    }
    var body: some View {
        NavigationStack {
            Form {
                if !mapOnly {
                    Section("Serveurs GeoNature") {
                        LabeledContent("URL de GeoNature", value: model.account?.server.absoluteString ?? "")
                        LabeledContent("URL de TaxHub", value: model.catalog.settings["sync"]["taxhub_url"].text)
                    }
                    Section("Jeux de données") {
                        Selection(
                            title: "Jeu de données par défaut", choices: model.catalog.datasets, one: pref(\.dataset))
                    }
                    Section("Observateurs") {
                        Selection(
                            title: "Observateurs par défaut", choices: model.catalog.users, many: pref(\.observers))
                    }
                }
                Section("Carte") {
                    Toggle("Utiliser les fonds cartographiques", isOn: pref(\.useLayers))
                    Picker("Fond de carte", selection: pref(\.layer)) {
                        Text("Automatique").tag("")
                        ForEach(model.storage?.layers(model.catalog) ?? []) { layer in
                            Text(layer.name).tag(layer.source)
                        }
                    }
                    Picker("Couche vectorielle", selection: pref(\.vector)) {
                        Text("Aucune").tag("")
                        ForEach(model.storage?.vectors ?? [], id: \.self) { name in Text(name).tag(name) }
                    }
                    Button("Importer depuis Fichiers") { importing = true }
                    if loading { ProgressView("Importation…") }
                    Toggle("Afficher l’échelle", isOn: pref(\.scale))
                    Toggle("Afficher la boussole", isOn: pref(\.compass))
                    Toggle("Afficher le zoom", isOn: pref(\.zoom))
                }
            }.disabled(loading).navigationTitle("Paramètres").navigationBarTitleDisplayMode(.inline).toolbar {
                Button("Fermer") { dismiss() }
            }
        }.interactiveDismissDisabled(loading).fileImporter(isPresented: $importing, allowedContentTypes: [.data]) {
            result in
            guard let db = model.storage else { return }
            Task {
                loading = true
                defer { loading = false }
                do {
                    let url = try result.get()
                    let name = try await Task.detached { try db.importLayer(url) }.value
                    var p = model.preferences
                    if name.lowercased().hasSuffix(".mbtiles") {
                        p.useLayers = true
                        p.layer = name
                    } else {
                        p.vector = name
                    }
                    model.setPreferences(p)
                } catch { model.error = error.localizedDescription }
            }
        }
    }
}

struct Selection: View {
    let title: String
    let choices: [Choice]
    var one: Binding<Int>?
    var many: Binding<[Int]>?
    @State private var showing = false
    @State private var query = ""
    var selected: [Int] { many?.wrappedValue ?? [one?.wrappedValue ?? 0] }
    var body: some View {
        Button {
            query = ""
            showing = true
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                Text(title).font(.headline).foregroundStyle(.primary)
                let names = choices.filter { selected.contains($0.id) }
                if names.isEmpty { Text("Non défini").foregroundStyle(.secondary) }
                ForEach(names) { choice in
                    Text(choice.name).foregroundStyle(.secondary)
                    if one != nil && !choice.detail.isEmpty {
                        Text(choice.detail).font(.caption).lineLimit(3).foregroundStyle(.secondary)
                    }
                }
                Text("MODIFIER").font(.caption.bold()).foregroundStyle(Color.accent).frame(
                    maxWidth: .infinity, alignment: .trailing)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .sheet(isPresented: $showing) {
                NavigationStack {
                    List(
                        choices.filter { query.isEmpty || ($0.name + " " + $0.detail).localizedStandardContains(query) }
                    ) { item in
                        Button {
                            if let many {
                                if selected.contains(item.id) {
                                    many.wrappedValue.removeAll { $0 == item.id }
                                } else {
                                    many.wrappedValue.append(item.id)
                                }
                            } else {
                                one?.wrappedValue = item.id
                                showing = false
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(item.name).foregroundStyle(.primary)
                                    if !item.detail.isEmpty {
                                        Text(item.detail).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: selected.contains(item.id) ? "checkmark.square.fill" : "square")
                            }
                        }.buttonStyle(.plain)
                    }.searchable(text: $query, prompt: "Recherche").navigationTitle(title)
                        .navigationBarTitleDisplayMode(.inline).toolbar { Button("Valider") { showing = false } }
                }
            }
    }
}

struct DynamicFields: View {
    @Binding var values: Values
    let fields: [Field]
    @EnvironmentObject var model: Workspace
    var body: some View {
        ForEach(fields) { field in
            VStack(alignment: .leading, spacing: 10) {
                Text(field.label + (field.required ? " *" : "")).font(.headline)
                control(field)
            }.card()
        }
    }
    @ViewBuilder func control(_ f: Field) -> some View {
        let v = values.additional[f.id] ?? .null
        if f.widget == "nomenclature" {
            Selection(
                title: "Valeur", choices: model.catalog.options(f.nomenclature),
                one: Binding(get: { v.int ?? 0 }, set: { values.additional[f.id] = .id($0) }))
        } else if !f.choices.isEmpty {
            let multiple = ["checkbox", "multiselect"].contains(f.widget)
            ForEach(f.choices, id: \.self) { option in
                let raw = option["value"] == .null ? option : option["value"]
                let name = option["label"].text.isEmpty ? raw.text : option["label"].text
                let selected = multiple ? v.array.contains(raw) : v == raw
                Button {
                    if multiple {
                        values.additional[f.id] = .list(selected ? v.array.filter { $0 != raw } : v.array + [raw])
                    } else {
                        values.additional[f.id] = selected ? nil : raw
                    }
                } label: {
                    Label(name, systemImage: selected ? "checkmark.circle.fill" : "circle")
                }
            }
        } else if f.widget == "checkbox" || f.widget == "boolean" {
            Toggle(f.label, isOn: Binding(get: { v.yes }, set: { values.additional[f.id] = .bool($0) })).labelsHidden()
        } else if ["date", "time", "hour"].contains(f.widget) {
            let isDate = f.widget == "date"
            let fmt = Self.formatter(isDate)
            DatePicker(
                f.label,
                selection: Binding(
                    get: { fmt.date(from: v.text) ?? Date() },
                    set: { values.additional[f.id] = .string(fmt.string(from: $0)) }),
                displayedComponents: isDate ? [.date] : [.hourAndMinute]
            ).labelsHidden()
            if v == .null {
                Button(isDate ? "Aujourd’hui" : "Maintenant") {
                    values.additional[f.id] = .string(fmt.string(from: Date()))
                }
            }
        } else {
            if f.widget == "number" {
                TextField(
                    f.label,
                    value: Binding<Double?>(get: { v.double }, set: { values.additional[f.id] = $0.map(JSON.number) }),
                    format: .number.grouping(.never)
                ).keyboardType(.numbersAndPunctuation).textFieldStyle(.roundedBorder)
            } else {
                TextField(
                    f.label,
                    text: Binding(get: { v.text }, set: { values.additional[f.id] = $0.isEmpty ? nil : .string($0) }),
                    axis: f.widget == "textarea" ? .vertical : .horizontal
                ).textFieldStyle(.roundedBorder)
            }
        }
    }
    static func formatter(_ date: Bool) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = date ? "yyyy-MM-dd" : "HH:mm"
        return f
    }
}
struct Nomenclatures: View {
    @EnvironmentObject var model: Workspace
    @Binding var values: Values
    let taxon: Taxon
    let keys: [String]
    var body: some View {
        ForEach(keys, id: \.self) { key in
            let choices = model.catalog.options(key, for: taxon)
            if !choices.isEmpty {
                Selection(
                    title: model.catalog.labels[key] ?? Self.names[key] ?? key, choices: choices,
                    one: Binding(get: { values.codes[key] ?? 0 }, set: { values.codes[key] = $0 })
                ).card()
            }
        }
    }
    static let names = [
        "METH_OBS": "Techniques d’observation", "ETA_BIO": "État biologique", "STADE_VIE": "Stade de vie",
        "SEXE": "Sexe", "OBJ_DENBR": "Objet du dénombrement", "TYP_DENBR": "Type de dénombrement",
    ]
}
