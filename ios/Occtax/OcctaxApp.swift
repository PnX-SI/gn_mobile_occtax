import SwiftUI

@main struct OcctaxApp: App {
    @StateObject private var model = Workspace()
    var body: some Scene {
        WindowGroup {
            Group {
                if model.account == nil { Login() } else { Home() }
            }.overlay {
                if !model.busy.isEmpty {
                    ZStack {
                        Color.black.opacity(0.35).ignoresSafeArea()
                        ProgressView(model.busy).padding(28).background(
                            .regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .sheet(isPresented: $model.needsLogin) { Login().errors(model) }
            .errors(model).environmentObject(model).preferredColorScheme(.light)
            .tint(.accent).environment(\.locale, Locale(identifier: "fr_FR"))
        }
    }
}
extension Color {
    static let primaryGreen = Color(red: 67 / 255, green: 160 / 255, blue: 71 / 255)
    static let darkGreen = Color(red: 0, green: 112 / 255, blue: 26 / 255)
    static let accent = Color(red: 244 / 255, green: 81 / 255, blue: 30 / 255)
}
extension View {
    func errors(_ model: Workspace) -> some View {
        alert("Occtax", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
    }
    func card() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).padding(12).background(
            .white, in: RoundedRectangle(cornerRadius: 4)
        ).shadow(color: .black.opacity(0.18), radius: 1, y: 1).padding(.horizontal, 7).padding(.vertical, 4)
    }
}
struct Bar<Actions: View>: View {
    let title: String
    var subtitle: String = ""
    var back: (() -> Void)?
    var menu = false
    @ViewBuilder var actions: () -> Actions
    var body: some View {
        HStack(spacing: 12) {
            if let back {
                Button(action: back) {
                    Image(systemName: menu ? "line.3.horizontal" : "arrow.left").frame(width: 36, height: 44)
                }.accessibilityLabel(menu ? "Menu" : "Retour")
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 20, weight: .medium))
                if !subtitle.isEmpty { Text(subtitle).font(.subheadline) }
            }.lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 0)
            actions().font(.system(size: 18, weight: .medium))
        }.padding(.horizontal, 14).frame(minHeight: 56).foregroundStyle(.white).tint(.white).background(
            Color.primaryGreen
        ).background(Color.darkGreen.ignoresSafeArea(edges: .top))
    }
}
struct ActionButton: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    var fill: Color = .accent
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .semibold)).textCase(.uppercase).frame(
            maxWidth: .infinity, minHeight: 42
        ).foregroundStyle(enabled ? .white : Color.secondary).background(
            enabled ? fill : Color(white: 0.87), in: RoundedRectangle(cornerRadius: 4)
        ).opacity(configuration.isPressed ? 0.7 : 1)
    }
}
struct Floating: View {
    var label: String = ""
    var icon = "plus"
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack {
                Image(systemName: icon).font(.title3)
                if !label.isEmpty { Text(label.uppercased()).font(.system(size: 14, weight: .semibold)) }
            }.padding(.horizontal, label.isEmpty ? 0 : 20).frame(minWidth: 56, minHeight: 56).foregroundStyle(.white)
                .background(Color.accent, in: Capsule()).shadow(color: .black.opacity(0.24), radius: 4, y: 3)
        }.padding(16)
    }
}
struct Login: View {
    @EnvironmentObject var model: Workspace
    @State private var server = ""
    @State private var user = ""
    @State private var password = ""
    var body: some View {
        VStack(spacing: 0) {
            Bar(title: "Authentification", back: model.account == nil ? nil : { model.needsLogin = false }) {}
            ScrollView {
                VStack(spacing: 26) {
                    Image(systemName: "person.fill").resizable().scaledToFit().frame(height: 70).padding(.top, 40)
                    Group {
                        TextField(
                            "URL de GeoNature", text: $server,
                            prompt: Text("URL de GeoNature").foregroundColor(.white.opacity(0.8))
                        ).keyboardType(.URL).textContentType(.URL)
                        TextField(
                            "Identifiant", text: $user, prompt: Text("Identifiant").foregroundColor(.white.opacity(0.8))
                        ).textContentType(.username)
                        SecureField(
                            "Mot de passe", text: $password,
                            prompt: Text("Mot de passe").foregroundColor(.white.opacity(0.8))
                        ).textContentType(.password)
                    }.textInputAutocapitalization(.never).autocorrectionDisabled().padding(16).overlay(
                        RoundedRectangle(cornerRadius: 4).stroke(.white.opacity(0.85)))
                    Button("Se connecter") {
                        Task {
                            await model.connect(server: server, login: user, password: password)
                            password = ""
                        }
                    }.buttonStyle(ActionButton()).disabled(
                        user.isEmpty || server.isEmpty || password.isEmpty || !model.busy.isEmpty)
                    if !model.busy.isEmpty { ProgressView(model.busy).tint(.white) }
                }.foregroundStyle(.white).padding(.horizontal, 36)
            }.background(
                LinearGradient(
                    colors: [.darkGreen, Color(red: 0, green: 0.09, blue: 0.02)], startPoint: .top, endPoint: .bottom
                ).ignoresSafeArea())
        }.onAppear {
            server = model.lastServer
            user = model.account?.login ?? ""
        }
    }
}
struct Home: View {
    @EnvironmentObject var model: Workspace
    @State private var drawer = false
    @State private var map = false
    @State private var settings = false
    @State private var about = false
    @State private var showDraft = true
    @State private var showReady = true
    @State private var editor: Record?
    @State private var deletion: Record?
    @State private var review: Record?
    var filtered: [Record] { model.records.filter { $0.ready ? showReady : showDraft } }
    var body: some View {
        ZStack(alignment: .leading) {
            VStack(spacing: 0) {
                Bar(title: "Occtax", back: { withAnimation { drawer = true } }, menu: true) {
                    Button {
                        map.toggle()
                    } label: {
                        Image(systemName: map ? "list.bullet" : "map")
                    }.accessibilityLabel(map ? "Vue liste" : "Vue carte")
                    Menu {
                        Toggle("En cours", isOn: $showDraft)
                        Toggle("Terminé", isOn: $showReady)
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease")
                    }.accessibilityLabel("Filtres")
                    Button {
                        Task { await model.upload() }
                    } label: {
                        Image(systemName: "icloud.and.arrow.up")
                    }.disabled(!model.records.contains { $0.ready && $0.transfer.pending == nil }).accessibilityLabel(
                        "Envoyer les relevés")
                }
                if let notice = model.notice {
                    HStack {
                        Text(notice).font(.footnote)
                        Spacer()
                        Button {
                            model.notice = nil
                        } label: {
                            Image(systemName: "xmark")
                        }
                    }.padding(12).background(Color.primaryGreen.opacity(0.1))
                }
                ZStack(alignment: .bottomTrailing) {
                    if map {
                        FieldMap(position: .constant(nil), records: filtered, onSelect: open)
                    } else if filtered.isEmpty {
                        VStack(spacing: 14) {
                            Text(
                                model.catalog.updated == nil
                                    ? "Fichier de paramétrage manquant."
                                    : model.records.isEmpty
                                        ? "Aucun relevé en cours.\nCréer un nouveau relevé via le bouton +."
                                        : "Aucun relevé pour ce filtre."
                            ).multilineTextAlignment(.center).foregroundStyle(.secondary)
                            if model.catalog.updated == nil {
                                Button("Mettre à jour les données") { Task { await model.refresh() } }
                            }
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List(filtered) { item in
                            Button {
                                open(item)
                            } label: {
                                row(item)
                            }.buttonStyle(.plain)
                                .contextMenu {
                                    if !item.transfer.locked {
                                        Button("Supprimer", role: .destructive) { deletion = item }
                                    }
                                }
                                .swipeActions {
                                    if !item.transfer.locked {
                                        Button("Supprimer", role: .destructive) { deletion = item }
                                    }
                                }
                        }.listStyle(.plain).safeAreaInset(edge: .bottom) { Color.clear.frame(height: 75) }
                    }
                    if model.canEdit { Floating { editor = model.newRecord() }.accessibilityLabel("Nouveau relevé") }
                }
            }
            if drawer {
                Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { withAnimation { drawer = false } }
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 7) {
                        Image(systemName: "person.circle.fill").font(.system(size: 50))
                        Text(model.account?.name ?? "").bold()
                        Text(model.account?.server.absoluteString ?? "").font(.caption)
                    }.padding(20).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.white).background(
                        Color.primaryGreen.ignoresSafeArea())
                    Group {
                        Button {
                            drawer = false
                            settings = true
                        } label: {
                            Label("Paramètres", systemImage: "gearshape.fill")
                        }
                        Button {
                            drawer = false
                            Task { await model.refresh() }
                        } label: {
                            Label("Mettre à jour les données", systemImage: "arrow.triangle.2.circlepath")
                        }
                        Text(
                            model.catalog.updated.map { "Dernière synchronisation\n" + $0.formatted() }
                                ?? "Jamais synchronisé"
                        ).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            drawer = false
                            model.logout()
                        } label: {
                            Label("Se déconnecter", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                        Button {
                            drawer = false
                            about = true
                        } label: {
                            Label("À propos", systemImage: "info.circle")
                        }
                    }.padding(.horizontal, 16)
                }.padding(.bottom, 24).frame(width: 305).background(.white).foregroundStyle(.primary).tint(.primary)
                    .transition(.move(edge: .leading))
            }
        }
        .task(id: model.account?.scope) {
            if let date = model.catalog.updated, date.timeIntervalSinceNow < -model.catalog.syncInterval {
                await model.refresh(automatic: true)
            }
        }
        .fullScreenCover(item: $editor) { item in Editor(record: item).errors(model) }
        .sheet(isPresented: $settings) { Settings().errors(model) }
        .sheet(item: $review) { item in TransferReview(record: item) }
        .alert(
            "Souhaitez-vous supprimer ce relevé ?",
            isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion
        ) { item in
            Button("Supprimer", role: .destructive) { model.remove(item) }
            Button("Annuler", role: .cancel) {}
        }
        .alert("Occtax Mobile", isPresented: $about) {
            Button("OK") {}
            Link("Code source", destination: URL(string: "https://github.com/PnX-SI/gn_mobile_occtax")!)
        } message: {
            Text("Portage iPhone · 2.8.1\nGeoNature · PnX-SI\nGNU GPL v3")
        }
    }
    func open(_ item: Record) { if item.transfer.locked { review = item } else { editor = item } }
    func row(_ item: Record) -> some View {
        HStack {
            Circle().fill(item.transfer.pending != nil ? Color.red : item.ready ? .primaryGreen : .orange).frame(
                width: 13, height: 13)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.start.formatted(date: .long, time: .omitted)).bold()
                Text(model.catalog.datasets.first { $0.id == item.dataset }?.name ?? "Jeu de données non défini").font(
                    .subheadline)
                Text(item.occurrences.map(\.taxon.name).joined(separator: ", ")).lineLimit(2).font(.caption)
            }
            Spacer()
            VStack(alignment: .trailing) {
                Text(item.transfer.pending != nil ? "À vérifier" : item.ready ? "Terminé" : "En cours").padding(
                    .horizontal, 9
                ).padding(.vertical, 4).background(Color(white: 0.91), in: Capsule())
                Text(item.occurrences.count == 1 ? "1 taxon" : "\(item.occurrences.count) taxons")
            }.font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 6).contentShape(Rectangle())
    }
}
struct TransferReview: View {
    let record: Record
    @EnvironmentObject var model: Workspace
    @Environment(\.dismiss) var dismiss
    @State private var confirm = false
    @State private var message = ""
    var body: some View {
        NavigationStack {
            Form {
                Text("Relevé distant · \(record.transfer.remoteID.map(String.init) ?? "inconnu")")
                Text("Occurrences confirmées · \(record.transfer.sent) / \(record.occurrences.count)")
                if let step = record.transfer.pending {
                    Text(
                        "Réponse manquante pour « \(step) ». Vérifiez le serveur avec l’administrateur avant toute reprise. Un renvoi non vérifié peut créer un doublon."
                    )
                    if step.hasPrefix("Taxon ") {
                        Button("Vérifier cette occurrence sur le serveur") {
                            Task {
                                do {
                                    try await model.confirm(record)
                                    dismiss()
                                } catch { message = error.localizedDescription }
                            }
                        }.disabled(!model.busy.isEmpty)
                        if !message.isEmpty { Text(message) }
                    }
                    Button("L’écriture est absente, autoriser la reprise") { confirm = true }
                } else {
                    Text(
                        "Envoi interrompu. Relancez l’envoi depuis l’accueil pour reprendre à la dernière étape confirmée."
                    )
                }
                ForEach(record.occurrences) { Text($0.taxon.name) }
            }.disabled(!model.busy.isEmpty).navigationTitle("Vérifier l’envoi").toolbar {
                Button("Fermer") { dismiss() }
            }
            .confirmationDialog("Absence confirmée dans GeoNature ?", isPresented: $confirm, titleVisibility: .visible)
            {
                Button("Autoriser un nouvel essai", role: .destructive) {
                    var copy = record
                    copy.transfer.pending = nil
                    if model.save(copy) { dismiss() }
                }
            }
        }
    }
}
