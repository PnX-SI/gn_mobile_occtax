import SwiftUI

struct Editor: View {
    @State var record: Record
    @EnvironmentObject var model: Workspace
    @Environment(\.dismiss) var dismiss
    @State private var page = 0
    @State private var taxon: Taxon?
    @State private var current = 0
    @State private var advanced = false
    @State private var filters = false
    @State private var search = false
    @State private var comment = false
    @State private var count: Count?
    @State private var deleteOccurrence: Occurrence?
    @State private var deleteCount: Count?
    @State private var finishing = false
    var catalog: Catalog { model.catalog }
    let pages = [
        "Pointage", "Observateur & date", "Choix du taxon", "Informations", "Dénombrements", "Bilan de la saisie",
    ]
    var allowed: Bool {
        switch page {
        case 0: return record.position?.valid == true
        case 1: return record.validHeader(catalog)
        case 2: return taxon != nil
        case 3: return record.occurrences[current].values.valid(catalog.additional("OCCURENCE", record.dataset))
        case 4: return !record.occurrences[current].counts.isEmpty
        default: return record.valid(catalog)
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            Bar(
                title: "\(page+1) - " + pages[page], subtitle: (3...4).contains(page) ? taxon?.name ?? "" : "",
                back: close
            ) {
                if page == 2 {
                    Button {
                        search.toggle()
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }.accessibilityLabel("Recherche")
                    Button {
                        filters = true
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease")
                    }.accessibilityLabel("Filtres")
                }
                if page == 5 {
                    Button {
                        comment = true
                    } label: {
                        Image(systemName: "text.bubble.fill")
                    }.accessibilityLabel("Commentaire général")
                }
            }
            GeometryReader { geo in
                Color.accent.frame(width: geo.size.width / 6).offset(x: geo.size.width * Double(page) / 6)
            }.frame(height: 3)
            Group {
                switch page {
                case 0: FieldMap(position: $record.position)
                case 1: header
                case 2: Taxa(catalog: catalog, record: record, choice: $taxon, search: $search, filters: $filters)
                case 3: information
                case 4: counts
                default: summary
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(white: 0.99))
            Divider()
            HStack(spacing: 5) {
                if page > 0 { Button("Précédent") { previous() } } else { Color.clear.frame(height: 42) }
                Button(page == 5 ? "Terminer" : "Suivant") { next() }.buttonStyle(
                    ActionButton(fill: page == 5 ? .primaryGreen : .accent)
                ).disabled(!allowed).accessibilityIdentifier("next")
            }.padding(5).buttonStyle(ActionButton())
        }
        .onChange(of: record) { _, value in
            if !finishing {
                var copy = value
                copy.ready = false
                model.save(copy)
            }
        }
        .onChange(of: record.dataset) { refreshFields() }
        .sheet(isPresented: $comment) {
            NavigationStack {
                TextEditor(text: $record.comment).padding().navigationTitle("Commentaire général")
                    .navigationBarTitleDisplayMode(.inline).toolbar { Button("Valider") { comment = false } }
            }
        }
        .fullScreenCover(item: $count) { item in
            CountEditor(count: item, taxon: record.occurrences[current].taxon, dataset: record.dataset) { updated in
                if let i = record.occurrences[current].counts.firstIndex(where: { $0.id == updated.id }) {
                    record.occurrences[current].counts[i] = updated
                } else {
                    record.occurrences[current].counts.append(updated)
                }
                remember(updated.values)
            }.errors(model)
        }
        .confirmationDialog(
            "Supprimer le taxon et ses dénombrements ?",
            isPresented: Binding(get: { deleteOccurrence != nil }, set: { if !$0 { deleteOccurrence = nil } }),
            titleVisibility: .visible, presenting: deleteOccurrence
        ) { item in
            Button("Supprimer", role: .destructive) {
                record.occurrences.removeAll { $0.id == item.id }
                taxon = nil
                current = 0
            }
        }
        .confirmationDialog(
            "Supprimer ce dénombrement ?",
            isPresented: Binding(get: { deleteCount != nil }, set: { if !$0 { deleteCount = nil } }),
            titleVisibility: .visible, presenting: deleteCount
        ) { item in
            Button("Supprimer", role: .destructive) {
                record.occurrences[current].counts.removeAll { $0.id == item.id }
            }
        }
    }
    var header: some View {
        ScrollView {
            Selection(title: "Observateurs", choices: catalog.users, many: $record.observers).card()
            Selection(title: "Jeu de données", choices: catalog.datasets, one: $record.dataset).card()
            VStack(alignment: .leading, spacing: 10) {
                Text("Date").font(.headline)
                DatePicker(
                    catalog.endDate ? "Début" : "Date du relevé", selection: $record.start, in: ...Date(),
                    displayedComponents: catalog.hours ? [.date, .hourAndMinute] : [.date]
                )
                .onChange(of: record.start) { if record.end < record.start { record.end = record.start } }
                if catalog.endDate {
                    DatePicker(
                        "Fin", selection: $record.end, in: record.start...max(Date(), record.start),
                        displayedComponents: catalog.hours ? [.date, .hourAndMinute] : [.date])
                }
            }.card()
            DynamicFields(values: $record.values, fields: catalog.additional("RELEVE", record.dataset))
        }
    }
    var information: some View {
        let keys = catalog.keys("information", advanced: advanced)
        return ScrollView {
            Nomenclatures(
                values: $record.occurrences[current].values, taxon: record.occurrences[current].taxon, keys: keys)
            if keys.contains("determiner") {
                TextField("Déterminateur", text: $record.occurrences[current].determiner).card()
            }
            if keys.contains("comment") {
                TextField("Commentaire", text: $record.occurrences[current].comment, axis: .vertical).card()
            }
            DynamicFields(
                values: $record.occurrences[current].values, fields: catalog.additional("OCCURENCE", record.dataset))
            if catalog.keys("information") != catalog.keys("information", advanced: false) {
                Button(advanced ? "Masquer les informations avancées" : "Informations avancées") { advanced.toggle() }
                    .buttonStyle(ActionButton()).padding(.horizontal, 44).padding(.top, 12)
            }
        }
    }
    var counts: some View {
        ZStack(alignment: .bottomTrailing) {
            if record.occurrences[current].counts.isEmpty {
                Text("Aucun dénombrement").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(record.occurrences[current].counts) { item in
                    Button {
                        count = item
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Effectif · \(item.min) – \(item.max)").font(.headline)
                            Text(description(item.values)).font(.subheadline)
                            if !item.photos.isEmpty { Label("\(item.photos.count) média(s)", systemImage: "photo") }
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .swipeActions { Button("Supprimer", role: .destructive) { deleteCount = item } }
                        .contextMenu { Button("Supprimer", role: .destructive) { deleteCount = item } }
                }.listStyle(.plain).safeAreaInset(edge: .bottom) { Color.clear.frame(height: 80) }
            }
            Floating { addCount() }.accessibilityLabel("Ajouter un dénombrement")
        }
    }
    var summary: some View {
        ZStack(alignment: .bottomTrailing) {
            List {
                if !record.comment.isEmpty { Text(record.comment).italic() }
                ForEach(record.occurrences) { occ in
                    Button {
                        edit(occ)
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(occ.taxon.name).font(.headline)
                            HStack {
                                ForEach([occ.taxon.kingdom, occ.taxon.group].filter { !$0.isEmpty }, id: \.self) {
                                    name in
                                    Text(name).font(.caption).padding(7).background(Color(white: 0.92), in: Capsule())
                                }
                            }
                            Text(description(occ.values)).font(.subheadline)
                            Text(occ.counts.count == 1 ? "1 dénombrement" : "\(occ.counts.count) dénombrements").font(
                                .subheadline.bold()
                            ).foregroundStyle(occ.counts.isEmpty ? Color.red : .primary)
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .swipeActions { Button("Supprimer", role: .destructive) { deleteOccurrence = occ } }
                        .contextMenu { Button("Supprimer", role: .destructive) { deleteOccurrence = occ } }
                }
            }.listStyle(.plain).safeAreaInset(edge: .bottom) { Color.clear.frame(height: 80) }
            if record.occurrences.isEmpty {
                Text("Aucune saisie.\nAjouter un nouveau taxon via le bouton +.").multilineTextAlignment(.center)
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Floating {
                taxon = nil
                search = false
                page = 2
            }.accessibilityLabel("Ajouter un taxon")
        }
    }
    func description(_ values: Values) -> String {
        values.codes.sorted { $0.key < $1.key }.compactMap { key, id in catalog.options(key).first { $0.id == id }?.name
        }.joined(separator: ", ")
    }
    func refreshFields() {
        record.values.apply(catalog.additional("RELEVE", record.dataset))
        for i in record.occurrences.indices {
            record.occurrences[i].values.apply(catalog.additional("OCCURENCE", record.dataset))
            for j in record.occurrences[i].counts.indices {
                record.occurrences[i].counts[j].values.apply(catalog.additional("DENOMBREMENT", record.dataset))
            }
        }
    }
    func close() {
        guard model.error == nil else { return }
        dismiss()
    }
    func remember(_ values: Values) {
        if catalog.settings["nomenclature"]["save_default_values"].yes {
            model.sessionDefaults.merge(values.codes) { _, new in new }
        }
    }
    func addCount() {
        let t = record.occurrences[current].taxon
        count = Count(
            values: model.values(Count.keys, taxon: t, fields: catalog.additional("DENOMBREMENT", record.dataset)))
    }
    func edit(_ item: Occurrence) {
        current = record.occurrences.firstIndex { $0.id == item.id } ?? 0
        taxon = item.taxon
        advanced = false
        page = 3
    }
    func previous() {
        if page == 5 {
            if !record.occurrences.isEmpty, taxon != nil, current < record.occurrences.count {
                page = 4
            } else {
                page = 1
            }
        } else if page == 2 && !record.occurrences.isEmpty && taxon == nil {
            page = 5
        } else {
            page -= 1
        }
    }
    func next() {
        switch page {
        case 1: page = record.occurrences.isEmpty ? 2 : 5
        case 2:
            guard let t = taxon else { return }
            if let existing = record.occurrences.first(where: { $0.taxon.id == t.id }) {
                edit(existing)
                return
            }
            let occ = Occurrence(
                taxon: t,
                values: model.values(Occurrence.keys, taxon: t, fields: catalog.additional("OCCURENCE", record.dataset))
            )
            record.occurrences.append(occ)
            edit(occ)
        case 3:
            remember(record.occurrences[current].values)
            page = 4
            if record.occurrences[current].counts.isEmpty { addCount() }
        case 5:
            var completed = record
            completed.ready = true
            if model.save(completed) {
                finishing = true
                dismiss()
            }
        default: page += 1
        }
    }
}
