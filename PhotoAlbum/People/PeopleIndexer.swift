import BackgroundTasks
import Network
import Photos
import SwiftData
import SwiftUI
import UIKit

/// 사진 한 장을 불러온 결과.
enum FaceImageLoad {
    case image(CGImage)
    /// iCloud에만 있고, 이번에는 내려받지 않았다.
    case inCloud
    /// 그 밖의 이유로 못 불러왔다. 다음에 다시 시도한다.
    case failed
}

/// 얼굴을 찾을 사진을 내주는 곳. 테스트에서는 가짜로 바꾼다.
protocol FacePhotoSource: Sendable {
    /// 보관함의 사진 ID(최근 사진부터). 여기 없는 사진의 얼굴은 지운다.
    func assetIDs() -> [String]
    /// 얼굴을 찾을 이미지(긴 변 약 1024px, 바로 선 방향). iCloud에만 있는 사진은 `allowNetwork`일 때만 받는다.
    func image(for assetID: String, allowNetwork: Bool) -> CGImage?
    /// `image(for:allowNetwork:)`와 같되, 못 불러온 까닭(iCloud에만 있음)을 알려 준다.
    func load(_ assetID: String, allowNetwork: Bool) -> FaceImageLoad
}

extension FacePhotoSource {
    func load(_ assetID: String, allowNetwork: Bool) -> FaceImageLoad {
        image(for: assetID, allowNetwork: allowNetwork).map(FaceImageLoad.image) ?? .failed
    }
}

/// 사진 보관함에서 사진을 읽는다.
struct PhotoKitFaceSource: FacePhotoSource {
    static let targetPixels: CGFloat = 1024

    func assetIDs() -> [String] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        // 스크린샷은 보지 않는다. 분석할 사진이 줄고, 영상 통화·SNS 캡처에서 엉뚱한 사람이 생기지 않는다.
        // 가져오기 조건의 비트 연산(`mediaSubtypes & …`)은 스크린샷이 아닌 사진까지 뺀다(시뮬레이터 사진 6장 중 5장). 가져온 뒤 거른다.
        var ids: [String] = []
        PHAsset.fetchAssets(with: .image, options: options).enumerateObjects { asset, _, _ in
            if !asset.mediaSubtypes.contains(.photoScreenshot) { ids.append(asset.localIdentifier) }
        }
        return ids
    }

    func image(for assetID: String, allowNetwork: Bool) -> CGImage? {
        if case .image(let image) = load(assetID, allowNetwork: allowNetwork) { return image }
        return nil
    }

    /// 동기 요청이라 Swift 동시성 스레드에서 부르지 않는다(`PeopleIndexer.workQueue`에서 부른다).
    func load(_ assetID: String, allowNetwork: Bool) -> FaceImageLoad {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else { return .failed }
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = allowNetwork
        var result: UIImage?
        var inCloud = false
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: Self.targetPixels, height: Self.targetPixels),
            contentMode: .aspectFit,
            options: options
        ) { image, info in
            result = image
            inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
        }
        guard let result else { return inCloud && !allowNetwork ? .inCloud : .failed }
        return Self.upright(result).map(FaceImageLoad.image) ?? .failed
    }

    /// 사진의 방향 정보를 반영해 바로 선 이미지로 그린다. 얼굴 찾기와 정렬이 같은 픽셀을 보게 한다.
    static func upright(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cg = image.cgImage { return cg }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }.cgImage
    }
}

/// 인물 기능 설정. 동의하고 켠 사람만 얼굴을 분석한다.
enum PeopleSettings {
    static let enabledKey = "people.enabled"
    static let iCloudOnWiFiKey = "people.iCloudOnWiFi"

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// iCloud에만 있는 사진을 Wi‑Fi일 때 내려받아 분석할지. 기본은 켬: 대부분의 보관함은 사진 대부분이
    /// iCloud에만 있고, 기기 안 썸네일(긴 변 120px 이하)로는 얼굴을 거의 찾지 못한다.
    static let downloadsOnWiFiByDefault = true
    static var downloadsOnWiFi: Bool {
        get { UserDefaults.standard.object(forKey: iCloudOnWiFiKey) as? Bool ?? downloadsOnWiFiByDefault }
        set { UserDefaults.standard.set(newValue, forKey: iCloudOnWiFiKey) }
    }
}

/// 얼굴 분석 한 단계: 사진 한 장 → 찾은 얼굴(상자·임베딩·품질). 테스트에서 가짜 부품을 넣는다.
struct FacePipeline: Sendable {
    var detector: any FaceDetecting
    var aligner: any FaceAligning
    var embedder: any FaceEmbedder

    func faces(in image: CGImage) throws -> [(box: CGRect, embedding: [Float], quality: Float)] {
        let found = try detector.detect(in: image)
        guard !found.isEmpty, let rgb = RGBImage(image) else { return [] }
        let chips = found.compactMap { face in aligner.chip(from: rgb, landmarks: face.landmarks).map { (face, $0) } }
        let vectors = try embedder.embeddings(for: chips.map(\.1))
        let w = CGFloat(image.width), h = CGFloat(image.height)
        return zip(chips, vectors).map { item, vector in
            let box = item.0.box
            return (CGRect(x: box.minX / w, y: box.minY / h, width: box.width / w, height: box.height / h), vector, item.0.quality)
        }
    }
}

/// 보관함의 사진에서 얼굴을 찾아 사람별로 묶는다.
///
/// - 첫 분석은 충전 중이고 기기가 쉴 때 `BGProcessingTask`로 하고, 앱이 켜져 있으면 앞에서 조금씩 한다.
/// - 사진이 늘거나 지워지면(`PHPhotoLibraryChangeObserver`) 바뀐 사진만 다시 본다.
/// - 사진마다 기록을 남겨, 중간에 멈춰도 다음에 이어서 한다.
/// - 모든 처리는 기기 안에서만 한다. 얼굴 이미지와 임베딩을 밖으로 보내지 않는다.
@MainActor
final class PeopleIndexer: NSObject, ObservableObject {
    static let shared = PeopleIndexer()
    /// Info.plist의 `BGTaskSchedulerPermittedIdentifiers`(`$(PRODUCT_BUNDLE_IDENTIFIER).people-index`)와 같은 값.
    /// 번들 ID를 바꾸면 두 곳이 함께 바뀐다.
    nonisolated static let backgroundTaskID = (Bundle.main.bundleIdentifier ?? "dev.dh.pholio") + ".people-index"
    /// 사진 불러오기와 얼굴 분석. iCloud 원본을 받는 동기 요청이 Swift 동시성 스레드를 오래 잡지 않게 따로 돈다.
    nonisolated private static let workQueue = DispatchQueue(label: "pholio.people-index", qos: .utility)

    /// 진행: 본 사진 수와 이번에 볼 전체 수. 쉬고 있으면 nil.
    @Published private(set) var progress: (done: Int, total: Int)?
    /// 사람 목록이 바뀔 때마다 올라간다. 화면이 다시 읽는 신호.
    @Published private(set) var revision = 0
    @Published private(set) var lastError: String?
    /// iCloud에만 있어 건너뛴 사진 수. iCloud 사진을 받도록 켜면 다시 본다.
    @Published private(set) var cloudOnlyCount = 0

    private(set) var container: ModelContainer?
    /// 앨범 저장소. 지운 인물 앨범의 사람을 무료 한도와 앨범 한도에서 빼는 데 쓴다. 앱이 뜰 때 넣는다.
    var albumContainer: ModelContainer?
    private var store: FaceStore?
    private var task: Task<Void, Never>?
    /// 작업을 시작하거나 멈출 때마다 오른다. 멈춘 작업이 늦게 끝나도 새 작업의 상태를 건드리지 않게 한다.
    private var generation = 0
    /// 마지막 분석이 남은 사진 없이 끝났는지. 아니면 백그라운드 작업을 다시 맡긴다.
    private(set) var lastRunComplete = true
    /// 사진 보관함 변경 감시를 이미 등록했는지.
    private var observing = false
    private var source: any FacePhotoSource = PhotoKitFaceSource()
    private var pipeline: FacePipeline?
    var clusterer = AverageLinkageClusterer()
    /// 사람에 안 붙은 얼굴이 이만큼 쌓이면 전체를 다시 묶는다.
    var reclusterEvery = 150
    /// 도는 동안 사진이 바뀌었으면 끝난 뒤 한 번 더 본다.
    private var needsRerun = false
    private let wifi = NWPathMonitor(requiredInterfaceType: .wifi)
    /// 데이터 걱정 없는 Wi‑Fi에 연결돼 있는지. 감지가 아직 안 끝났으면 nil.
    private var onWiFi: Bool?

    override init() {
        super.init()
        wifi.pathUpdateHandler = { path in
            let ok = path.status == .satisfied && !path.isExpensive && !path.isConstrained
            Task { @MainActor in PeopleIndexer.shared.wifiChanged(ok) }
        }
        wifi.start(queue: .global(qos: .utility))
    }

    /// 테스트에서 저장소·사진·부품을 바꿔 끼운다.
    func configure(container: ModelContainer, source: any FacePhotoSource, pipeline: FacePipeline) {
        stop()
        self.container = container
        store = FaceStore(modelContainer: container)
        self.source = source
        self.pipeline = pipeline
    }

    /// 앱이 켜질 때. 저장소를 열고, 켜 둔 사람이면 남은 사진을 이어서 본다.
    func prepare() {
        #if DEBUG
        if seedDemoIfRequested() { return }
        #endif
        if container == nil {
            do {
                let container = try FaceStoreContainer.make()
                self.container = container
                store = FaceStore(modelContainer: container)
            } catch {
                lastError = String(describing: error)
            }
        }
        if !observing {
            observing = true
            PHPhotoLibrary.shared().register(self)
        }
        if canRun { start() }
    }

    private var canRun: Bool {
        guard PeopleSettings.isEnabled else { return false }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return status == .authorized || status == .limited
    }

    /// 앞에서 조금씩 분석한다. 이미 돌고 있으면 그대로 둔다.
    func start() {
        guard task == nil, let store else { return }
        if pipeline == nil {
            do {
                pipeline = FacePipeline(detector: VisionFaceDetector(), aligner: DlibFaceAligner(), embedder: try CoreMLFaceEmbedder())
            } catch {
                lastError = String(describing: error)
                return
            }
        }
        guard let pipeline else { return }
        let source = source
        let clusterer = clusterer
        let reclusterEvery = reclusterEvery
        generation += 1
        let current = generation
        lastRunComplete = false
        task = Task { [weak self] in
            // Wi‑Fi 감지가 끝나기 전에 시작하면(앱을 막 켰거나 백그라운드에서 깨어났을 때) iCloud 사진을 건너뛴다.
            await self?.waitForNetworkState()
            let allowNetwork = await MainActor.run { PeopleSettings.downloadsOnWiFi && self?.onWiFi == true }
            let complete = await Self.run(store: store, source: source, pipeline: pipeline, clusterer: clusterer,
                                          reclusterEvery: reclusterEvery, allowNetwork: allowNetwork) { done, total in
                await MainActor.run {
                    guard let self, self.generation == current else { return }
                    self.progress = total == 0 ? nil : (done, total)
                    self.revision += 1
                }
            }
            let cloudOnly = await store.cloudOnlyAssetIDs().count
            await MainActor.run {
                // 멈춘 뒤 새 작업이 시작됐으면 그 작업의 핸들과 진행을 그대로 둔다.
                guard let self, self.generation == current else { return }
                self.cloudOnlyCount = cloudOnly
                self.lastRunComplete = complete
                self.progress = nil
                self.task = nil
                self.revision += 1
                if self.needsRerun, self.canRun {
                    self.needsRerun = false
                    self.start()
                }
            }
        }
    }

    /// Wi‑Fi에 붙으면 건너뛴 iCloud 사진을 이어서 본다.
    private func wifiChanged(_ ok: Bool) {
        let joined = ok && onWiFi != true
        onWiFi = ok
        guard joined, PeopleSettings.downloadsOnWiFi, cloudOnlyCount > 0, canRun else { return }
        if task == nil { start() } else { needsRerun = true }
    }

    /// Wi‑Fi 감지가 끝날 때까지 잠깐(최대 3초) 기다린다.
    private func waitForNetworkState() async {
        var waited = 0
        while onWiFi == nil, waited < 30 {
            try? await Task.sleep(for: .milliseconds(100))
            waited += 1
        }
    }

    func stop() {
        generation += 1
        task?.cancel()
        task = nil
        progress = nil
    }

    /// 지금 설정(iCloud 사진 받기)으로 처음부터 다시 돈다. 이미 본 사진은 건너뛴다.
    func restart() {
        stop()
        if canRun { start() }
    }

    /// 지금 분석이 돌고 있는지.
    var isIndexing: Bool { task != nil }

    /// 다 끝날 때까지 기다린다(테스트·백그라운드 작업용).
    func wait() async {
        await task?.value
    }

    /// 분석을 멈추고 저장된 얼굴 데이터를 모두 지운다. 기능을 끌 때.
    func deleteAll() {
        stop()
        store = nil
        container = nil
        FaceStoreContainer.deleteFiles()
        revision += 1
        if let container = try? FaceStoreContainer.make() {
            self.container = container
            store = FaceStore(modelContainer: container)
        }
    }

    #if DEBUG
    /// UI 테스트용(`-peopleReset YES`): 켜기 전 상태에서 시작한다. 앱이 뜰 때 한 번만 부른다.
    nonisolated static func resetIfRequested() {
        guard UserDefaults.standard.bool(forKey: "peopleReset") else { return }
        PeopleSettings.isEnabled = false
        FaceStoreContainer.deleteFiles()
    }

    /// UI 테스트·캡처용(`-peopleDemo YES`): 시뮬레이터는 Vision 얼굴 찾기가 돌지 않아, 메모리 저장소에
    /// 보관함 사진으로 두 사람을 만들어 둔다. 실제 분석은 하지 않는다.
    /// 시뮬레이터 기본 사진은 6장이라, 첫 사람은 앞 6장에, 둘째 사람은 목록 위에 보이도록(사진 5장 이상) 앞 5장에 함께 나온 것으로 둔다.
    private func seedDemoIfRequested() -> Bool {
        guard UserDefaults.standard.bool(forKey: "peopleDemo") else { return false }
        // 켜짐 상태는 실행 인자(`-people.enabled YES`)로 준다. 기기 설정에 남기지 않는다.
        guard container == nil, let container = try? FaceStoreContainer.make(inMemory: true) else { return true }
        self.container = container
        let store = FaceStore(modelContainer: container)
        self.store = store
        let ids = PhotoKitFaceSource().assetIDs()
        Task {
            func face(_ person: Int, _ index: Int, x: CGFloat) -> (box: CGRect, embedding: [Float], quality: Float) {
                var vector = [Float](repeating: 0, count: 128)
                vector[person] = 1
                vector[2 + index] = 0.05
                return (CGRect(x: x, y: 0.2, width: 0.3, height: 0.3), vector, 0.8)
            }
            for (index, id) in ids.prefix(6).enumerated() {
                let faces = [face(0, index, x: 0.1)] + (index < PersonSummary.frequentMinimum ? [face(1, index, x: 0.6)] : [])
                await store.add(assetID: id, faces: faces, clusterer: clusterer)
            }
            await store.recluster(using: clusterer)
            revision += 1
        }
        return true
    }
    #endif

    // MARK: 사용자 보정(화면에서 부른다)

    /// 앱에서 지운 사진의 얼굴을 바로 지운다. 다음 분석을 기다리지 않아 인물 수가 곧바로 맞는다.
    func forget(assetIDs: Set<String>) async {
        guard let store, !assetIDs.isEmpty else { return }
        await store.remove(assetIDs: assetIDs)
        revision += 1
    }

    func rename(_ id: UUID, to name: String) async { await store?.rename(id, to: name); revision += 1 }
    func merge(_ source: UUID, into target: UUID) async { await merge([source], into: target) }
    func merge(_ sources: [UUID], into target: UUID) async {
        for source in sources { await store?.merge(source, into: target) }
        revision += 1
    }
    func backup(_ source: UUID, mergingInto target: UUID) async -> FaceStore.PersonBackup? {
        await store?.backup(source, mergingInto: target)
    }
    func restore(_ backup: FaceStore.PersonBackup) async {
        await store?.restore(backup)
        revision += 1
    }
    func exclude(faces: Set<UUID>, from person: UUID) async { await store?.exclude(faceIDs: faces, from: person); revision += 1 }
    /// "이 사람 아님"을 하고, 되돌릴 때 쓸 직전 모습을 돌려준다.
    func excludeUndoably(faces: Set<UUID>, from person: UUID) async -> FaceStore.ExclusionBackup? {
        guard let store else { return nil }
        let backup = await store.exclusionBackup(faceIDs: faces, from: person)
        await store.exclude(faceIDs: faces, from: person)
        revision += 1
        return backup
    }
    func restore(_ backup: FaceStore.ExclusionBackup) async {
        await store?.restore(backup)
        revision += 1
    }
    func setHidden(_ id: UUID, _ hidden: Bool) async { await store?.setHidden(id, hidden); revision += 1 }
    /// 사람을 인물 앨범과 잇는다. 무료 한도(`ProStore.freePersonLimit`)를 넘으면 잇지 않고 false.
    @discardableResult
    func link(_ id: UUID, toAlbum albumID: UUID) async -> Bool {
        guard canLink(id) else { return false }
        await store?.link(id, toAlbum: albumID)
        revision += 1
        return true
    }

    /// 이 사람을 인물 앨범과 새로 이을 수 있는지(무료는 한 사람까지). 이미 이어진 사람은 언제나 된다.
    /// 인물 앨범을 지웠으면 그 사람은 세지 않는다. 지운 뒤 다른 사람으로 다시 만들 수 있다.
    func canLink(_ id: UUID) -> Bool {
        guard container != nil else { return false }
        let linked = linkedPeople()
        return ProStore.shared.canLinkPerson(alreadyLinked: linked.contains { $0.person == id }, linkedCount: linked.count)
    }

    /// 사람과 이어진 인물 앨범 가운데 아직 있는 것. 앨범 한도에 세지 않는다.
    func linkedAlbumIDs() -> Set<UUID> {
        Set(linkedPeople().map(\.album))
    }

    /// 이 앨범과 이어진 사람.
    func linkedPerson(toAlbum albumID: UUID) -> UUID? {
        linkedPeople().first { $0.album == albumID }?.person
    }

    /// 앨범과 이어진 사람과 그 앨범. 앨범 저장소를 알면 지워진 앨범의 연결은 뺀다.
    private func linkedPeople() -> [(person: UUID, album: UUID)] {
        guard let container else { return [] }
        let people = (try? ModelContext(container).fetch(FetchDescriptor<Person>(predicate: #Predicate { $0.albumID != nil }))) ?? []
        let pairs = people.compactMap { person in person.albumID.map { (person: person.id, album: $0) } }
        guard let existing = existingAlbumIDs() else { return pairs }
        return pairs.filter { existing.contains($0.album) }
    }

    /// 앨범 저장소에 있는 앨범. 저장소를 모르거나 읽지 못하면 nil(그때는 연결을 모두 센다).
    private func existingAlbumIDs() -> Set<UUID>? {
        guard let albumContainer else { return nil }
        var descriptor = FetchDescriptor<Album>()
        descriptor.propertiesToFetch = [\.id]
        guard let albums = try? ModelContext(albumContainer).fetch(descriptor) else { return nil }
        return Set(albums.map(\.id))
    }
    func reject(_ source: UUID, notSameAs target: UUID) async { await store?.reject(source, notSameAs: target); revision += 1 }

    // MARK: 분석

    /// 아직 안 본 사진을 차례로 본다. 보관함에서 사라진 사진의 얼굴은 지운다.
    /// iCloud에만 있는 사진은 `allowNetwork`가 아니면 한 번 확인한 뒤로는 건너뛴다.
    /// 볼 사진을 다 봤으면 true, 중간에 멈췄으면 false.
    @discardableResult
    nonisolated static func run(
        store: FaceStore,
        source: any FacePhotoSource,
        pipeline: FacePipeline,
        clusterer: AverageLinkageClusterer,
        reclusterEvery: Int,
        allowNetwork: Bool,
        batch: Int = 20,
        progress: @escaping @Sendable (Int, Int) async -> Void
    ) async -> Bool {
        let library = source.assetIDs()
        let indexed = await store.indexedAssetIDs()
        let cloudOnly = await store.cloudOnlyAssetIDs()
        let current = Set(library)
        await store.remove(assetIDs: indexed.union(cloudOnly).subtracting(current))
        let skip = allowNetwork ? indexed : indexed.union(cloudOnly)
        let pending = library.filter { !skip.contains($0) }
        guard !pending.isEmpty else {
            await progress(0, 0)
            return true
        }
        await progress(0, pending.count)
        var done = 0
        // 재묶음 뒤에도 한 번만 나온 얼굴(지나가는 사람)은 사람에 붙지 않고 남는다. 남은 수가 아니라
        // 지난 재묶음 뒤로 새로 생긴 미배정 얼굴만 센다. 남은 수를 세면 배치마다 전체를 다시 묶는다.
        var sinceRecluster = 0
        for start in stride(from: 0, to: pending.count, by: batch) {
            if Task.isCancelled { break }
            for id in pending[start..<min(start + batch, pending.count)] {
                if Task.isCancelled { break }
                done += 1
                // 사진을 못 불러왔거나(iCloud에만 있음) 분석이 실패하면 "본 사진"으로 남기지 않아 다음에 다시 본다.
                let (faces, inCloud) = await analyze(id, source: source, pipeline: pipeline, allowNetwork: allowNetwork)
                if inCloud { await store.markCloudOnly(id) }
                guard let faces else { continue }
                let assigned = await store.add(assetID: id, faces: faces, clusterer: clusterer)
                sinceRecluster += faces.count - assigned
            }
            await store.save()
            if sinceRecluster >= reclusterEvery, !Task.isCancelled {
                await store.recluster(using: clusterer)
                sinceRecluster = 0
            }
            await progress(done, pending.count)
            await Task.yield()
        }
        await store.save()
        // 멈췄으면(백그라운드 시간이 끝났거나 설정이 바뀜) 무거운 재묶음 없이 바로 끝낸다. 다음 실행이 마저 묶는다.
        if Task.isCancelled { return false }
        // 다 봤으면 남은 얼굴까지 한 번 묶는다.
        await store.recluster(using: clusterer)
        return true
    }

    typealias FoundFaces = [(box: CGRect, embedding: [Float], quality: Float)]

    /// 사진 한 장을 불러와 얼굴을 찾는다. 전용 큐에서 돌려 협력 스레드를 막지 않는다.
    /// 사진 한 장의 임시 메모리(1024px 이미지, 칩)는 바로 돌려준다.
    nonisolated private static func analyze(
        _ id: String, source: any FacePhotoSource, pipeline: FacePipeline, allowNetwork: Bool
    ) async -> (faces: FoundFaces?, inCloud: Bool) {
        await withCheckedContinuation { continuation in
            workQueue.async {
                let result: (FoundFaces?, Bool) = autoreleasepool {
                    switch source.load(id, allowNetwork: allowNetwork) {
                    case .image(let image): (try? pipeline.faces(in: image), false)
                    case .inCloud: (nil, true)
                    case .failed: (nil, false)
                    }
                }
                continuation.resume(returning: result)
            }
        }
    }

    // MARK: 백그라운드 작업

    /// 앱이 뜰 때 한 번 등록한다(Info.plist의 BGTaskSchedulerPermittedIdentifiers와 같은 ID).
    nonisolated static func registerBackgroundTask() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: backgroundTaskID, using: nil) { task in
            guard let task = task as? BGProcessingTask else { return }
            Task { @MainActor in PeopleIndexer.shared.handle(task) }
        }
    }

    /// 남은 사진이 있으면 충전 중일 때 이어서 하도록 맡긴다.
    func scheduleBackgroundTask() {
        guard PeopleSettings.isEnabled else { return }
        let request = BGProcessingTaskRequest(identifier: Self.backgroundTaskID)
        request.requiresExternalPower = true
        request.requiresNetworkConnectivity = false
        try? BGTaskScheduler.shared.submit(request)
    }

    private func handle(_ task: BGProcessingTask) {
        prepare()
        guard canRun else {
            task.setTaskCompleted(success: true)
            return
        }
        let run = BackgroundRun(task)
        // 시간이 끝나면 바로 멈추고 알린다. 늦게 알리면 iOS가 앱을 끝내고 다음 실행 기회도 줄인다.
        task.expirationHandler = {
            Task { @MainActor in
                PeopleIndexer.shared.stop()
                run.finish(success: false)
            }
        }
        start()
        Task {
            await wait()
            run.finish(success: true)
        }
    }
}

/// 백그라운드 작업 한 번. 끝났다고 한 번만 알리고, 남은 사진이 있으면 다음 작업을 맡긴다.
/// 백그라운드에서 깨어난 앱은 장면 상태가 바뀌지 않아 `RootView`의 예약이 불리지 않을 수 있다.
@MainActor
private final class BackgroundRun {
    private let task: BGProcessingTask
    private var finished = false

    init(_ task: BGProcessingTask) { self.task = task }

    func finish(success: Bool) {
        guard !finished else { return }
        finished = true
        if !PeopleIndexer.shared.lastRunComplete { PeopleIndexer.shared.scheduleBackgroundTask() }
        task.setTaskCompleted(success: success)
    }
}

extension PeopleIndexer: PHPhotoLibraryChangeObserver {
    /// 사진이 늘거나 지워지면 바뀐 사진만 다시 본다. 이미 본 사진은 기록이 있어 건너뛴다.
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in
            guard self.canRun else { return }
            if self.task == nil { self.start() } else { self.needsRerun = true }
        }
    }
}
