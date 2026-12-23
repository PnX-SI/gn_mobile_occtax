import SwiftUI
import PhotosUI

struct CountEditor: View {
    @State var count: Count
    let taxon: Taxon
    let dataset: Int
    let save: (Count) -> Void
    @EnvironmentObject var model: Workspace
    @Environment(\.dismiss) var dismiss
    @State private var picked: [PhotosPickerItem] = []
    @State private var taking = false
    @State private var importing = false
    @State private var discard = false
    @State private var preview: UIImage?
    var fields: [Field] { model.catalog.additional("DENOMBREMENT", dataset) }
    var body: some View {
        VStack(spacing: 0) {
            Bar(title: "Dénombrement", subtitle: taxon.name, back: { discard = true }) {
                Button("SAUVEGARDER") {
                    save(count)
                    dismiss()
                }.font(.caption.bold()).disabled(
                    count.min < 0 || count.max < count.min || !count.values.valid(fields) || importing
                ).accessibilityIdentifier("saveCount")
            }
            ScrollView {
                Nomenclatures(values: $count.values, taxon: taxon, keys: model.catalog.keys("counting"))
                VStack(alignment: .leading, spacing: 12) {
                    Text("Effectif").font(.headline)
                    HStack {
                        number("Minimum", $count.min)
                        number("Maximum", $count.max)
                    }.onChange(of: count.min) { if count.min > count.max { count.max = count.min } }
                    if count.min > count.max {
                        Text("Le maximum doit être supérieur ou égal au minimum.").foregroundStyle(.red)
                    }
                }.card()
                DynamicFields(values: $count.values, fields: fields)
                VStack(alignment: .leading, spacing: 14) {
                    Text("Médias").font(.headline)
                    HStack {
                        PhotosPicker(selection: $picked, matching: .images) {
                            Label("Photothèque", systemImage: "photo")
                        }
                        Spacer()
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button {
                                taking = true
                            } label: {
                                Label("Photo", systemImage: "camera")
                            }
                        }
                    }
                    if importing { ProgressView() }
                    ForEach(count.photos, id: \.self) { id in
                        if let url = model.storage?.photo(id), let image = UIImage(contentsOfFile: url.path) {
                            HStack {
                                Button {
                                    preview = image
                                } label: {
                                    Image(uiImage: image).resizable().scaledToFit().frame(height: 95)
                                }
                                Spacer()
                                Button("Retirer", role: .destructive) { count.photos.removeAll { $0 == id } }
                            }
                        }
                    }
                }.card()
            }.scrollDismissesKeyboard(.interactively)
        }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            importing = true
            Task {
                defer {
                    importing = false
                    picked = []
                }
                for item in items {
                    do {
                        guard let data = try await item.loadTransferable(type: Data.self),
                            let image = UIImage(data: data)
                        else { throw Failure("Image illisible.") }
                        try attach(image)
                    } catch { model.error = error.localizedDescription }
                }
            }
        }
        .sheet(isPresented: $taking) {
            Camera { image in
                taking = false
                if let image { do { try attach(image) } catch { model.error = error.localizedDescription } }
            }
        }
        .sheet(isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil } })) {
            if let preview { Image(uiImage: preview).resizable().scaledToFit() }
        }
        .confirmationDialog("Abandonner les changements ?", isPresented: $discard, titleVisibility: .visible) {
            Button("Abandonner", role: .destructive) { dismiss() }
        }
    }
    func number(_ name: String, _ value: Binding<Int>) -> some View {
        VStack(alignment: .leading) {
            Text(name).font(.caption)
            TextField(name, value: value, format: .number.grouping(.never)).keyboardType(.numberPad).textFieldStyle(
                .roundedBorder)
        }
    }
    func attach(_ image: UIImage) throws {
        guard let data = image.jpegData(compressionQuality: 0.9), let db = model.storage else {
            throw Failure("Conversion en JPEG impossible.")
        }
        count.photos.append(try db.savePhoto(data))
    }
}
private struct Camera: UIViewControllerRepresentable {
    let completion: (UIImage?) -> Void
    func makeCoordinator() -> Delegate { Delegate(completion) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    final class Delegate: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let done: (UIImage?) -> Void
        init(_ done: @escaping (UIImage?) -> Void) { self.done = done }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) { done(info[.originalImage] as? UIImage) }
    }
}
