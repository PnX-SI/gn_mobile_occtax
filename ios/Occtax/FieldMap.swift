import SwiftUI
import MapKit

extension Position {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}
final class Marker: MKPointAnnotation { var record: Record? }
final class MapControl: NSObject, ObservableObject, MKMapViewDelegate, CLLocationManagerDelegate {
    weak var map: MKMapView?
    let gps = CLLocationManager()
    var zones: [Zone] = []
    var select: ((Record) -> Void)?
    var update: ((Position?) -> Void)?
    var minZoom = 0.0, maxZoom = 21.0, editZoom = 0.0
    @Published var warning: String?
    @Published var zoom = 0.0
    func locate() {
        gps.delegate = self
        switch gps.authorizationStatus {
        case .notDetermined: gps.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            map?.showsUserLocation = true
            gps.requestLocation()
        default: warning = "Autorisez la localisation dans Réglages pour utiliser le GPS."
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus != .notDetermined { locate() }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        warning = error.localizedDescription
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let location = locations.last {
            map?.setRegion(
                MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 500, longitudinalMeters: 500),
                animated: true)
        }
    }
    func magnify(_ factor: Double) {
        guard let map else { return }
        let r = map.visibleMapRect
        let w = r.width * factor, h = r.height * factor
        map.setVisibleMapRect(MKMapRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h), animated: true)
    }
    func place(_ point: CLLocationCoordinate2D) {
        guard zoom + 0.05 >= editZoom else {
            warning = "Zoomez au niveau \(Int(editZoom)) pour pointer le relevé."
            return
        }
        let id = zones.first { $0.contains(point) }?.id
        update?(Position(latitude: point.latitude, longitude: point.longitude, area: id))
    }
    @objc func pressed(_ sender: UILongPressGestureRecognizer) {
        guard sender.state == .began, let map else { return }
        place(map.convert(sender.location(in: map), toCoordinateFrom: map))
    }
    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
        guard mapView.bounds.width > 0, mapView.visibleMapRect.width > 0 else { return }
        let level = log2(MKMapRect.world.width / mapView.visibleMapRect.width * mapView.bounds.width / 256)
        guard level.isFinite else { return }
        DispatchQueue.main.async { self.zoom = level }
        if level < minZoom - 0.1 || level > maxZoom + 0.1 {
            magnify(pow(2, level - min(max(level, minZoom), maxZoom)))
        }
    }
    func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        if let tile = overlay as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: tile) }
        if let polygon = overlay as? MKPolygon {
            let renderer = MKPolygonRenderer(polygon: polygon)
            renderer.strokeColor = .systemOrange
            renderer.lineWidth = 1.5
            renderer.fillColor = UIColor.orange.withAlphaComponent(0.08)
            return renderer
        }
        return MKOverlayRenderer(overlay: overlay)
    }
    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard let marker = annotation as? Marker else { return nil }
        let pin = MKMarkerAnnotationView(annotation: marker, reuseIdentifier: nil)
        pin.markerTintColor = marker.record?.ready == true ? UIColor(Color.primaryGreen) : UIColor(Color.accent)
        pin.glyphImage = UIImage(systemName: "leaf.fill")
        pin.isDraggable = marker.record == nil
        return pin
    }
    func mapView(
        _ mapView: MKMapView, annotationView view: MKAnnotationView, didChange newState: MKAnnotationView.DragState,
        fromOldState oldState: MKAnnotationView.DragState
    ) {
        if newState == .ending, let point = view.annotation?.coordinate {
            place(point)
            view.dragState = .none
        }
    }
    func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
        if let pin = view.annotation as? Marker, let record = pin.record {
            select?(record)
            mapView.deselectAnnotation(pin, animated: false)
        }
    }
}
private struct MapCanvas: UIViewRepresentable {
    let control: MapControl
    let db: Storage
    let catalog: Catalog
    let prefs: Preferences
    let position: Position?
    let records: [Record]
    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        control.map = map
        map.delegate = control
        map.showsCompass = prefs.compass
        map.showsScale = prefs.scale
        map.isPitchEnabled = false
        let config = catalog.map
        control.editZoom = config["min_zoom_editing"].double ?? 0
        control.minZoom = max(0, min(20, config["min_zoom"].double ?? 1))
        control.maxZoom = max(control.minZoom, min(22, config["max_zoom"].double ?? 21))
        let bounds = config["max_bounds"].array.compactMap { a -> MKMapPoint? in
            guard a.array.count == 2, let lat = a.array[0].double, let lon = a.array[1].double else { return nil }
            return MKMapPoint(CLLocationCoordinate2D(latitude: lat, longitude: lon))
        }
        if bounds.count == 2 {
            let rect = MKMapRect(
                x: min(bounds[0].x, bounds[1].x), y: min(bounds[0].y, bounds[1].y),
                width: abs(bounds[0].x - bounds[1].x), height: abs(bounds[0].y - bounds[1].y))
            map.cameraBoundary = MKMapView.CameraBoundary(mapRect: rect)
        }
        if prefs.useLayers {
            let layers = db.layers(catalog)
            if let layer = layers.first(where: { $0.source == prefs.layer })
                ?? (prefs.layer.isEmpty ? layers.first : nil)
            {
                let tile: MKTileOverlay?
                if layer.source.hasPrefix("https://") {
                    tile = MKTileOverlay(urlTemplate: layer.template)
                } else {
                    tile = try? OfflineTiles(file: db.directory.appending(path: layer.source))
                }
                if let tile {
                    tile.canReplaceMapContent = true
                    map.addOverlay(tile, level: .aboveLabels)
                }
            }
        }
        control.zones = []
        if db.vectors.contains(prefs.vector) {
            control.zones = (try? Zone.read(db.directory.appending(path: prefs.vector))) ?? []
            map.addOverlays(control.zones.map(\.polygon), level: .aboveLabels)
        }
        let coords = config["center"].array
        let center =
            position?.coordinate
            ?? CLLocationCoordinate2D(latitude: coords.first?.double ?? 46.5, longitude: coords.last?.double ?? 2.5)
        let level = position == nil ? (config["start_zoom"].double ?? 5) : max(15, control.editZoom)
        let span = 360 / pow(2, min(22, max(1, level))) * 1.5
        map.setRegion(
            MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)),
            animated: false)
        if control.update != nil {
            map.addGestureRecognizer(
                UILongPressGestureRecognizer(target: control, action: #selector(MapControl.pressed(_:))))
        }
        return map
    }
    func updateUIView(_ map: MKMapView, context: Context) {
        let pins = map.annotations.compactMap { $0 as? Marker }
        if control.update != nil {
            if let position {
                let pin = pins.first ?? Marker()
                pin.coordinate = position.coordinate
                if pins.isEmpty { map.addAnnotation(pin) }
            } else {
                map.removeAnnotations(pins)
            }
        } else if pins.compactMap(\.record).sorted(by: { $0.id.uuidString < $1.id.uuidString })
            != records.filter({ $0.position != nil }).sorted(by: { $0.id.uuidString < $1.id.uuidString })
        {
            map.removeAnnotations(pins)
            let markers = records.compactMap { record -> Marker? in
                guard let point = record.position else { return nil }
                let pin = Marker()
                pin.record = record
                pin.coordinate = point.coordinate
                return pin
            }
            map.showAnnotations(markers, animated: false)
        }
    }
}
struct FieldMap: View {
    @Binding var position: Position?
    var records: [Record] = []
    var onSelect: ((Record) -> Void)?
    @EnvironmentObject var model: Workspace
    @StateObject private var control = MapControl()
    @State private var settings = false
    var body: some View {
        ZStack {
            if let db = model.storage {
                canvas(db).id(
                    model.preferences.layer + model.preferences.vector + String(model.preferences.useLayers)
                        + String(model.preferences.scale) + String(model.preferences.compass))
            }
            if onSelect == nil {
                Image(systemName: "plus").foregroundStyle(.black).shadow(color: .white, radius: 1).allowsHitTesting(
                    false)
            }
            VStack {
                HStack(alignment: .top) {
                    if model.preferences.zoom {
                        VStack {
                            Button {
                                control.magnify(0.5)
                            } label: {
                                Image(systemName: "plus").frame(width: 44, height: 36)
                            }
                            Text(String(format: "%.1f", control.zoom)).font(.caption.monospacedDigit())
                            Button {
                                control.magnify(2)
                            } label: {
                                Image(systemName: "minus").frame(width: 44, height: 36)
                            }
                        }.background(.white, in: Capsule()).shadow(radius: 2)
                    }
                    Spacer()
                    Button {
                        settings = true
                    } label: {
                        Image(systemName: "square.3.layers.3d").frame(width: 46, height: 46).background(
                            .white, in: Circle()
                        ).shadow(radius: 2)
                    }.accessibilityLabel("Fonds de carte")
                }.padding(14).foregroundStyle(.black)
                Spacer()
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading) {
                        if let position {
                            Text(String(format: "%.5f, %.5f", position.latitude, position.longitude)).font(
                                .caption.monospacedDigit()
                            ).padding(6).background(.white)
                            Button("Supprimer le point") { self.position = nil }.buttonStyle(.borderedProminent)
                        }
                        if model.preferences.useLayers,
                            let layer = model.storage?.layers(model.catalog).first(where: {
                                $0.source == model.preferences.layer
                            }) ?? model.storage?.layers(model.catalog).first
                        {
                            Text(layer.source.contains("openstreetmap") ? "© OpenStreetMap contributors" : layer.name)
                                .font(.caption2).padding(3).background(.white.opacity(0.9))
                        }
                    }.padding(.leading, 12).padding(.bottom, 30)
                    Spacer()
                    VStack {
                        Button {
                            control.locate()
                        } label: {
                            Image(systemName: "location.fill").frame(width: 46, height: 46).background(
                                .white, in: Circle()
                            ).shadow(radius: 2)
                        }.foregroundStyle(.black).accessibilityLabel("Ma position")
                        if onSelect == nil {
                            Floating(icon: "mappin.and.ellipse") {
                                if let map = control.map { control.place(map.centerCoordinate) }
                            }.accessibilityLabel("Pointer ici")
                        }
                    }.padding(.bottom, onSelect == nil ? 0 : 94).padding(.trailing, onSelect == nil ? 0 : 20)
                }
            }
        }.sheet(isPresented: $settings) { Settings(mapOnly: true).errors(model) }
            .alert(
                "Pointage",
                isPresented: Binding(get: { control.warning != nil }, set: { if !$0 { control.warning = nil } })
            ) {
                Button("OK") {}
            } message: {
                Text(control.warning ?? "")
            }
    }
    func canvas(_ db: Storage) -> some View {
        control.select = onSelect
        if onSelect == nil { control.update = { position = $0 } }
        return MapCanvas(
            control: control, db: db, catalog: model.catalog, prefs: model.preferences, position: position,
            records: records)
    }
}
