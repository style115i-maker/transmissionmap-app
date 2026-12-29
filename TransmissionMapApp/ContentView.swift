import SwiftUI
import MapKit

// MARK: - Map (MKMapView: overlays only are rebuilt, so pan/zoom position is kept)

final class LineOverlay: MKMultiPolyline {
    var classKey = "66"
    var cable = false
    var highlightEdge = false
    var highlight = false
    var dimmed = false
}

struct RegionRequest: Equatable {
    var lat: Double
    var lng: Double
    var span: Double
    var token: Int
}

struct TransmissionMapView: UIViewRepresentable {
    let power: PowerData
    let visible: Set<String>
    let unlocked: Bool
    let selected: LineInfo?
    let satellite: Bool
    let regionRequest: RegionRequest

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsCompass = true
        map.showsScale = true
        map.setRegion(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 37.5, longitude: 137.5),
            span: MKCoordinateSpan(latitudeDelta: 14, longitudeDelta: 14)), animated: false)
        context.coordinator.lastRegionToken = regionRequest.token
        rebuild(map, coordinator: context.coordinator)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        map.mapType = satellite ? .hybrid : .standard
        let signature = signature()
        if signature != context.coordinator.lastSignature {
            rebuild(map, coordinator: context.coordinator)
        }
        if regionRequest.token != context.coordinator.lastRegionToken {
            context.coordinator.lastRegionToken = regionRequest.token
            map.setRegion(MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: regionRequest.lat, longitude: regionRequest.lng),
                span: MKCoordinateSpan(latitudeDelta: regionRequest.span, longitudeDelta: regionRequest.span)),
                animated: true)
        }
    }

    private func signature() -> String {
        let vis = VoltageClass.all.map { visible.contains($0.key) ? "1" : "0" }.joined()
        return vis + "|" + (unlocked ? "u" : "l") + "|" + (selected?.id ?? "-")
    }

    private func makeOverlay(segments: [Segment], vc: VoltageClass, cable: Bool,
                             dimmed: Bool, highlight: Bool = false, edge: Bool = false) -> LineOverlay? {
        let lines: [MKPolyline] = segments.compactMap { seg in
            let coords = seg.coordinates
            guard coords.count >= 2 else { return nil }
            return MKPolyline(coordinates: coords, count: coords.count)
        }
        guard !lines.isEmpty else { return nil }
        let overlay = LineOverlay(polylines: lines)
        overlay.classKey = vc.key
        overlay.cable = cable
        overlay.dimmed = dimmed
        overlay.highlight = highlight
        overlay.highlightEdge = edge
        return overlay
    }

    private func rebuild(_ map: MKMapView, coordinator: Coordinator) {
        coordinator.lastSignature = signature()
        map.removeOverlays(map.overlays)
        let dimmed = selected != nil
        for vc in VoltageClass.all where visible.contains(vc.key) && (unlocked || vc.free) {
            if let o = makeOverlay(segments: power.data[vc.key] ?? [], vc: vc, cable: false, dimmed: dimmed) {
                map.addOverlay(o, level: .aboveRoads)
            }
            if let o = makeOverlay(segments: power.cable[vc.key] ?? [], vc: vc, cable: true, dimmed: dimmed) {
                map.addOverlay(o, level: .aboveRoads)
            }
        }
        if let sel = selected {
            let vc = VoltageClass.byKey(sel.c)
            let match: (Segment) -> Bool = { seg in
                guard let n = seg.n else { return false }
                return n.split(separator: ";").contains { String($0) == sel.n }
            }
            let segs = (power.data[sel.c] ?? []).filter(match) + (power.cable[sel.c] ?? []).filter(match)
            if let edge = makeOverlay(segments: segs, vc: vc, cable: false, dimmed: false, edge: true) {
                map.addOverlay(edge, level: .aboveLabels)
            }
            if let hi = makeOverlay(segments: segs, vc: vc, cable: false, dimmed: false, highlight: true) {
                map.addOverlay(hi, level: .aboveLabels)
            }
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var lastSignature = ""
        var lastRegionToken = 0

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? LineOverlay else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKMultiPolylineRenderer(multiPolyline: line)
            let vc = VoltageClass.byKey(line.classKey)
            if line.highlightEdge {
                renderer.strokeColor = UIColor(red: 0.635, green: 0.110, blue: 0.686, alpha: 0.9)
                renderer.lineWidth = vc.width + 7
            } else if line.highlight {
                renderer.strokeColor = vc.uiColor
                renderer.lineWidth = vc.width + 3
            } else {
                renderer.strokeColor = vc.uiColor.withAlphaComponent(line.dimmed ? 0.18 : 0.9)
                renderer.lineWidth = vc.width
                if line.cable { renderer.lineDashPattern = [6, 4] }
            }
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }
    }
}

// MARK: - Badges (free / paid boundary is always visible, even after unlocking)

struct PriceBadge: View {
    let free: Bool
    let unlocked: Bool
    var body: some View {
        if free {
            Text("無料")
                .font(.caption.bold()).foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(Color.green, in: Capsule())
        } else if unlocked {
            Label("解放済み", systemImage: "lock.open.fill")
                .font(.caption.bold()).foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(Color.teal, in: Capsule())
        } else {
            Label("500円で解放", systemImage: "lock.fill")
                .font(.caption.bold()).foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(Color.orange, in: Capsule())
        }
    }
}

// MARK: - Main

struct ContentView: View {
    @EnvironmentObject var store: Store
    @State private var visible: Set<String> = ["500", "275", "154", "66"]
    @State private var query = ""
    @State private var selected: LineInfo?
    @State private var satellite = false
    @State private var showPaywall = false
    @State private var regionRequest = RegionRequest(lat: 37.5, lng: 137.5, span: 14, token: 0)

    private let regions: [(String, Double, Double, Double)] = [
        ("全国", 37.5, 137.5, 14), ("北海道", 43.4, 142.5, 5), ("東北", 39.3, 140.8, 5),
        ("関東", 35.9, 139.8, 3.5), ("中部・北陸", 36.3, 137.8, 4), ("関西", 34.7, 135.8, 3.5),
        ("中国・四国", 34.2, 133.2, 4.5), ("九州・沖縄", 31.5, 130.8, 6)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    legend
                    voltageGrid
                    searchSection
                    mapSection
                    if let sel = selected { selectedInfo(sel) }
                    regionChips
                    if let power = store.power {
                        statsSection(power)
                        operatorSection(power)
                    }
                    notesSection
                }
                .padding(16)
            }
            .navigationTitle("送電線マップ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("購入を復元", systemImage: "arrow.clockwise") {
                            Task { await store.restore() }
                        }
                        if !store.unlocked {
                            Button("500円で全解放", systemImage: "lock.open") { showPaywall = true }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .alert("お知らせ", isPresented: Binding(
                get: { store.purchaseMessage != nil },
                set: { if !$0 { store.purchaseMessage = nil } })) {
                Button("OK") { store.purchaseMessage = nil }
            } message: {
                Text(store.purchaseMessage ?? "")
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("エネルギー設備・送電線マップ")
                .font(.title2.bold())
            Text("日本の血液は送電線だ！")
                .font(.headline).foregroundStyle(.teal)
            Text("全国の架空送電線と地中ケーブルを、500kV・275kV・154kV・66kVの4階級に分けて色と線の太さで描いた地図です。登録分 約65,099km（架空線27,835区間＋地中ケーブル1,225区間）。")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var legend: some View {
        HStack(spacing: 8) {
            PriceBadge(free: true, unlocked: store.unlocked)
            Text("500kV・275kV級")
            PriceBadge(free: false, unlocked: store.unlocked)
            Text("154kV・66kV級と線名検索")
            Spacer()
        }
        .font(.caption)
    }

    private var voltageGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            ForEach(VoltageClass.all) { vc in
                Button {
                    if store.canView(vc) {
                        if visible.contains(vc.key) { visible.remove(vc.key) } else { visible.insert(vc.key) }
                    } else {
                        showPaywall = true
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(vc.label).font(.headline)
                            Spacer()
                            PriceBadge(free: vc.free, unlocked: store.unlocked)
                        }
                        Capsule().fill(vc.color).frame(height: vc.width + 2)
                        Text(vc.sub).font(.caption).foregroundStyle(.secondary)
                        Text(store.canView(vc) ? (visible.contains(vc.key) ? "表示中" : "非表示") : "タップで解放案内")
                            .font(.caption.bold())
                            .foregroundStyle(visible.contains(vc.key) && store.canView(vc) ? vc.color : .secondary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14)
                        .stroke(visible.contains(vc.key) && store.canView(vc) ? vc.color : Color.clear, lineWidth: 2))
                    .opacity(store.canView(vc) && !visible.contains(vc.key) ? 0.5 : 1)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var searchResults: [LineInfo] {
        guard store.unlocked, let power = store.power else { return [] }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return Array(power.lines.filter { $0.n.contains(q) || ($0.o ?? "").contains(q) }.prefix(12))
    }

    private var searchSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("線名・事業者検索").font(.headline)
                PriceBadge(free: false, unlocked: store.unlocked)
            }
            if store.unlocked {
                TextField("例：南いわき幹線、北陸電力", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                ForEach(searchResults) { line in
                    Button { select(line) } label: {
                        HStack(spacing: 10) {
                            Capsule().fill(VoltageClass.byKey(line.c).color)
                                .frame(width: 26, height: VoltageClass.byKey(line.c).width + 2)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(line.n).font(.subheadline.bold()).foregroundStyle(.primary)
                                Text("\(line.v)・\(line.o ?? "事業者不明")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(line.km, specifier: "%.1f")km")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
                if !query.isEmpty && searchResults.isEmpty {
                    Text("見つかりませんでした。名称のある4,531路線が対象です。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Button { showPaywall = true } label: {
                    HStack {
                        Image(systemName: "lock.fill")
                        Text("検索は500円の解放で使えます（4,531路線）")
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var mapSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let power = store.power {
                TransmissionMapView(power: power, visible: visible, unlocked: store.unlocked,
                                    selected: selected, satellite: satellite,
                                    regionRequest: regionRequest)
                    .frame(height: 520)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            } else {
                Text("データを読み込めませんでした。")
                    .frame(height: 200).frame(maxWidth: .infinity)
            }
            HStack(spacing: 14) {
                Text("破線＝地中ケーブル")
                Text("検索した線は太い縁取り、他の線は薄く表示")
                Spacer()
                Toggle("衛星", isOn: $satellite).labelsHidden()
                Text("衛星")
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func select(_ line: LineInfo) {
        selected = line
        visible.insert(line.c)
        let span = line.z <= 7 ? 4.0 : 2.0
        regionRequest = RegionRequest(lat: line.lat, lng: line.lng, span: span,
                                      token: regionRequest.token + 1)
    }

    private func selectedInfo(_ sel: LineInfo) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(sel.n).font(.headline)
                Text("\(sel.v)・\(sel.o ?? "事業者不明")・約\(sel.km, specifier: "%.1f")km・\(sel.seg)区間")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                store.toggleFavorite(sel)
            } label: {
                Image(systemName: store.favorites.contains(sel.id) ? "star.fill" : "star")
                    .foregroundStyle(.orange)
            }
            ShareLink(item: "\(sel.n)（\(sel.v)）— エネルギー設備・送電線マップ") {
                Image(systemName: "square.and.arrow.up")
            }
            Button("全国に戻る") {
                selected = nil
                regionRequest = RegionRequest(lat: 37.5, lng: 137.5, span: 14,
                                              token: regionRequest.token + 1)
            }
            .font(.caption.bold())
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var regionChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(regions, id: \.0) { region in
                    Button(region.0) {
                        regionRequest = RegionRequest(lat: region.1, lng: region.2, span: region.3,
                                                      token: regionRequest.token + 1)
                    }
                    .font(.subheadline.bold())
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Color.teal.opacity(0.15), in: Capsule())
                }
            }
        }
    }

    private func statsSection(_ power: PowerData) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("電圧別の内訳").font(.headline)
            Text("地域によって電圧の刻みが違うため、近い電圧を4階級にまとめています。併架線は最も高い電圧の階級に入れています。数値はOpenStreetMap登録分です。")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(VoltageClass.all) { vc in
                if let s = power.stats[vc.key] {
                    HStack(spacing: 10) {
                        Capsule().fill(vc.color).frame(width: 24, height: vc.width + 2)
                        Text(vc.label).font(.subheadline.bold()).frame(width: 76, alignment: .leading)
                        PriceBadge(free: vc.free, unlocked: store.unlocked)
                        Spacer()
                        Text("架空 \(Int(s.km))km・地中 \(Int(s.ckm))km")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func operatorSection(_ power: PowerData) -> some View {
        let rows = power.ops.map { (name: $0.key, total: $0.value.values.reduce(0) { $0 + $1.km }) }
            .sorted { $0.total > $1.total }
        return VStack(alignment: .leading, spacing: 8) {
            Text("電力会社別（事業者タグのある区間）").font(.headline)
            Text("OpenStreetMapで事業者が記録されている区間だけの集計です。各社の実際の設備量そのものではありません。")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(rows, id: \.name) { row in
                HStack {
                    Text(row.name).font(.subheadline)
                    Spacer()
                    Text("約\(Int(row.total))km").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("読み方と注意").font(.headline)
            Text("・階級の内訳：500kV級＝500kV、275kV級＝220・275kV（直流250kV含む）、154kV級＝110・132・154・187kVなど、66kV級＝66・77kV。")
            Text("・電力各社の公開系統図は座標データではないため、土台にはOpenStreetMapの送電線データを使っています。未登録の線や電圧不明の区間（約4,180区間）は描かれていません。電力会社の公式データではありません。")
            Text("・66kV未満の配電線は含みません。地中ケーブルは破線で、登録のあるものだけです。")
            Text("・線の位置は鉄塔を結んだ概略で、表示用に少し簡略化しています。工事・保安の判断には使わないでください。")
            Text("データ：© OpenStreetMap contributors（ODbL）／2026年12月28日抽出。架空線27,835区間・地中ケーブル1,225区間、66kV以上。線名検索は名称タグのある4,531路線です。")
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - Paywall

struct PaywallView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 44)).foregroundStyle(.orange)
                        .frame(maxWidth: .infinity)
                    Text("全電圧・検索を解放")
                        .font(.title2.bold()).frame(maxWidth: .infinity)
                    Text("500kVと275kV級は無料で見られます。154kV級・66kV級と線名・事業者検索（4,531路線）は、買い切りのアプリ内課金で解放されます。一度購入すれば追加料金はかかりません。")
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(VoltageClass.all) { vc in
                            HStack(spacing: 10) {
                                Capsule().fill(vc.color).frame(width: 30, height: vc.width + 2)
                                Text(vc.label).font(.subheadline.bold())
                                Spacer()
                                PriceBadge(free: vc.free, unlocked: store.unlocked)
                            }
                        }
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass").frame(width: 30)
                            Text("線名・事業者検索").font(.subheadline.bold())
                            Spacer()
                            PriceBadge(free: false, unlocked: store.unlocked)
                        }
                    }
                    Text(store.product?.displayPrice ?? "¥500")
                        .font(.title.bold()).frame(maxWidth: .infinity)
                    Button {
                        Task {
                            await store.purchase()
                            if store.unlocked { dismiss() }
                        }
                    } label: {
                        Text("購入して解放する")
                            .font(.headline).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, 14)
                            .background(Color.teal, in: RoundedRectangle(cornerRadius: 14))
                    }
                    Button("購入を復元") {
                        Task {
                            await store.restore()
                            if store.unlocked { dismiss() }
                        }
                    }
                    .font(.headline).foregroundStyle(.teal)
                    .frame(maxWidth: .infinity)
                    Text("買い切り型（非消耗型）のアプリ内課金です。月額料金はかかりません。データはOpenStreetMap登録分で、電力会社の公式データではありません。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .navigationTitle("解放")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }
}
