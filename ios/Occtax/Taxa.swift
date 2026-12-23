import SwiftUI

indirect enum TaxonQuery {
    case term(String), and(TaxonQuery, TaxonQuery), or(TaxonQuery, TaxonQuery), not(TaxonQuery)
    init(_ raw: String) {
        let tokens = String(raw.prefix(512)).replacingOccurrences(of: "(", with: " ( ").replacingOccurrences(
            of: ")", with: " ) "
        ).split(whereSeparator: \.isWhitespace).map(String.init)
        var i = 0
        func expression(_ level: Int) -> TaxonQuery {
            var node: TaxonQuery = .term("")
            if i >= tokens.count { return node }
            let token = tokens[i]
            i += 1
            if token == "(" {
                node = expression(0)
                if i < tokens.count, tokens[i] == ")" { i += 1 }
            } else if token == "NOT" {
                node = .not(expression(3))
            } else {
                node = .term(token.folded)
            }
            while i < tokens.count, tokens[i] != ")" {
                let op = tokens[i], priority = op == "OR" ? 1 : 2
                if priority <= level { break }
                if op == "OR" || op == "AND" { i += 1 }
                let other = expression(priority)
                node = op == "OR" ? .or(node, other) : .and(node, other)
            }
            return node
        }
        self = expression(0)
    }
    func matches(_ text: String) -> Bool {
        switch self {
        case .term(let value):
            let word = value.trimmingCharacters(in: CharacterSet(charactersIn: "*^"))
            if value.hasPrefix("^") { return text.hasPrefix(word) }
            if value.hasSuffix("*") {
                return text.split(whereSeparator: \.isWhitespace).contains { $0.hasPrefix(word) }
            }
            return word.isEmpty || text.contains(word)
        case .and(let a, let b): return a.matches(text) && b.matches(text)
        case .or(let a, let b): return a.matches(text) || b.matches(text)
        case .not(let a): return !a.matches(text)
        }
    }
}

struct Taxa: View {
    @EnvironmentObject var model: Workspace
    @State private var total = 0
    @State private var limit = 200
    let catalog: Catalog
    let record: Record
    @Binding var choice: Taxon?
    @Binding var search: Bool
    @Binding var filters: Bool
    @State private var query = ""
    @State private var common = false
    @State private var kingdom = ""
    @State private var group = ""
    @State private var observation = 0
    @State private var results: [Taxon] = []
    var area: [Int: ObservationArea] { catalog.areas[record.position?.area ?? -1] ?? [:] }
    var days: Int { catalog.settings["area_observation_duration"].int ?? 365 }
    var body: some View {
        VStack(spacing: 0) {
            if search {
                TextField("Recherche", text: $query).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .textFieldStyle(.roundedBorder).padding(10)
            }
            HStack {
                Text("\(total) taxons trouvés")
                Spacer()
                if observation != 0 || !kingdom.isEmpty || !group.isEmpty {
                    Button("Effacer les filtres") {
                        kingdom = ""
                        group = ""
                        observation = 0
                    }
                }
            }.font(.caption).padding(8)
            List {
                ForEach(results) { t in
                    Button {
                        choice = t
                    } label: {
                        HStack(spacing: 14) {
                            let name = common && !t.common.isEmpty ? t.common : t.name
                            Text(String(name.prefix(1))).font(.title2.bold()).foregroundStyle(Color.accent).frame(
                                width: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name).font(.headline)
                                Text(common ? t.name : t.common).font(.subheadline)
                                Text(t.full).font(.caption).lineLimit(1)
                                if let obs = area[t.id] {
                                    Text("\(obs.count) observations · \(obs.date)").font(.caption).foregroundStyle(
                                        Self.period(obs, days) == 1 ? .red : .gray)
                                }
                            }
                            Spacer()
                            Image(systemName: choice?.id == t.id ? "checkmark.square.fill" : "square").foregroundStyle(
                                choice?.id == t.id ? Color.accent : .gray)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                if results.count < total { ProgressView().id(limit).onAppear { limit += 200 } }
            }.listStyle(.plain)
        }
        .onChange(of: query) { limit = 200 }
        .task(id: [query, kingdom, group, String(observation), String(common), String(limit)].joined(separator: "\n")) {
            let text = query, rank = kingdom, sub = group, obs = observation, byCommon = common
            let areas = area, threshold = days
            let list =
                catalog.datasets.first { $0.id == record.dataset }?.taxonList
                ?? catalog.settings["sync"]["taxa_list_id"].int
            if !text.isEmpty { try? await Task.sleep(for: .milliseconds(150)) }
            guard !Task.isCancelled else { return }
            if let name = catalog.indexName, let db = model.storage {
                let f = TaxonFilter(
                    query: text, list: list, common: byCommon, kingdom: rank, group: sub, observation: obs,
                    days: threshold)
                let size = limit
                let work = Task.detached {
                    try TaxonIndex(db.directory.appending(path: name)).search(f, areas: areas, limit: size)
                }
                do {
                    let data = try await withTaskCancellationHandler(
                        operation: { try await work.value }, onCancel: { work.cancel() })
                    if !Task.isCancelled {
                        results = data.0
                        total = data.1
                    }
                } catch { if !Task.isCancelled { model.error = error.localizedDescription } }
                return
            }
            model.error = "Référentiel TaxHub indisponible. Mettez à jour les données."
        }
        .sheet(isPresented: $filters) {
            NavigationStack {
                Form {
                    Toggle("Afficher le nom vernaculaire", isOn: $common)
                    Section("Selon le rang taxonomique") {
                        Picker("Règne", selection: $kingdom) {
                            Text("Tous").tag("")
                            ForEach(Set(catalog.ranks.map(\.kingdom)).filter { !$0.isEmpty }.sorted(), id: \.self) {
                                Text($0).tag($0)
                            }
                        }.onChange(of: kingdom) { group = "" }
                        Picker("Groupe", selection: $group) {
                            Text("Tous").tag("")
                            ForEach(
                                Set(catalog.ranks.filter { kingdom.isEmpty || $0.kingdom == kingdom }.map(\.group))
                                    .filter { !$0.isEmpty }.sorted(), id: \.self
                            ) { Text($0).tag($0) }
                        }
                    }
                    if record.position?.area != nil {
                        Picker("Observations dans la maille", selection: $observation) {
                            Text("Toutes").tag(0)
                            Text("Plus de \(days) jours").tag(1)
                            Text("Moins de \(days) jours").tag(2)
                            Text("Jamais").tag(3)
                        }
                    }
                }.navigationTitle("Filtres sur les taxons").navigationBarTitleDisplayMode(.inline).toolbar {
                    Button("Valider") { filters = false }
                }
            }
        }
    }
    nonisolated static func period(_ obs: ObservationArea?, _ days: Int) -> Int {
        guard let obs else { return 3 }
        guard let date = ISO8601DateFormatter().date(from: obs.date + "T00:00:00Z") else {
            return obs.color.lowercased().contains("red") ? 1 : 2
        }
        return -date.timeIntervalSinceNow > Double(days) * 86400 ? 1 : 2
    }
}
