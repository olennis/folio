import Photos
import SwiftUI

/// 사진 보관함 접근 권한 상태.
@MainActor
final class PhotoAccess: ObservableObject {
    static let shared = PhotoAccess()

    @Published private(set) var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)

    var isFull: Bool { status == .authorized }

    func requestIfNeeded() async {
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        } else {
            status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        }
    }
}

enum PhotoLibrary {
    static let images = PHCachingImageManager()
    /// 식별자로 사진을 찾는 건 보관함 조회라 느리다. 스크롤하며 같은 사진을 다시 그릴 때 쓴다.
    private static let assets: NSCache<NSString, PHAsset> = {
        let cache = NSCache<NSString, PHAsset>()
        cache.countLimit = 5_000
        return cache
    }()
    /// 격자 썸네일. 스크롤해 되돌아왔을 때 빈칸 없이 바로 그린다.
    private static let thumbnails: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 600
        // 600×600 썸네일 한 장이 1.4MB라 장 수만으로는 수백 MB까지 갈 수 있다. 바이트로도 막는다.
        cache.totalCostLimit = 100 * 1024 * 1024
        return cache
    }()
    /// 이보다 작은 이미지만 썸네일로 기억한다. 크게 보는 사진은 메모리를 많이 써서 두지 않는다.
    private static let thumbnailPixels: CGFloat = 600

    /// 사진 권한을 받은 뒤에만 보관함을 읽는다. 권한을 정하기 전에 PhotoKit을 건드리면 iOS가 권한 창을
    /// 저절로 띄워, 처음 켤 때 안내보다 권한 창이 먼저 뜬다.
    static var canRead: Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return status == .authorized || status == .limited
    }

    static func asset(_ identifier: String) -> PHAsset? {
        guard !identifier.isEmpty, canRead else { return nil }
        if let cached = assets.object(forKey: identifier as NSString) { return cached }
        // 공유 앨범의 사진도 찾는다.
        let options = PHFetchOptions()
        options.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
        let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: options).firstObject
        if let asset { assets.setObject(asset, forKey: identifier as NSString) }
        return asset
    }

    private static func thumbnailKey(_ id: String, _ pixels: CGFloat, _ fill: Bool) -> NSString {
        "\(id)#\(Int(pixels))#\(fill)" as NSString
    }

    /// 전에 불러 둔 썸네일.
    static func cachedThumbnail(id: String, pixels: CGFloat, fill: Bool) -> UIImage? {
        guard pixels <= thumbnailPixels else { return nil }
        return thumbnails.object(forKey: thumbnailKey(id, pixels, fill))
    }

    /// 사진을 불러온다. 사진이 보관함에 없으면 nil. 빠른 저화질 뒤에 고화질이 한 번 더 올 수 있다.
    /// 돌려받은 요청 번호로 화면에서 사라진 칸의 요청을 취소할 수 있다.
    @discardableResult
    static func load(id: String, pixels: CGFloat, fill: Bool, completion: @escaping (UIImage) -> Void) -> PHImageRequestID? {
        guard let asset = asset(id) else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        let key = pixels <= thumbnailPixels ? thumbnailKey(id, pixels, fill) : nil
        return images.requestImage(
            for: asset,
            targetSize: CGSize(width: pixels, height: pixels),
            contentMode: fill ? .aspectFill : .aspectFit,
            options: options
        ) { result, info in
            guard let result else { return }
            if let key, (info?[PHImageResultIsDegradedKey] as? Bool) != true {
                thumbnails.setObject(result, forKey: key, cost: result.byteCost)
            }
            completion(result)
        }
    }

    static func creationDates(for identifiers: [String]) -> [String: Date] {
        var dates: [String: Date] = [:]
        guard canRead else { return dates }
        PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil).enumerateObjects { asset, _, _ in
            dates[asset.localIdentifier] = asset.creationDate
        }
        return dates
    }
}

/// 사진 보관함의 사진을 식별자로 불러와 그린다.
struct AssetImage: View {
    let id: String
    /// 불러올 긴 변의 픽셀 수
    var pixels: CGFloat = 900
    var contentMode: ContentMode = .fill
    var background = Color(.secondarySystemBackground)

    @State private var image: UIImage?
    @State private var missing = false
    @State private var request: PHImageRequestID?
    @ObservedObject private var access = PhotoAccess.shared

    var body: some View {
        background
            .overlay {
                if let image {
                    // 채우기로 그리면 사진이 틀 밖으로 넘친다. 넘친 부분이 터치를 가로채지 않게 한다.
                    Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                } else if missing {
                    Image(systemName: "photo").font(.title2).foregroundStyle(.tertiary)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: "\(id)#\(access.status.rawValue)") { load() }
            // 빨리 스크롤해 지나간 칸의 요청이 쌓여 보이는 칸을 늦추지 않게 한다.
            .onDisappear { cancel() }
    }

    private func load() {
        cancel()
        let fill = contentMode == .fill
        if let cached = PhotoLibrary.cachedThumbnail(id: id, pixels: pixels, fill: fill) {
            image = cached
            missing = false
            return
        }
        image = nil
        request = PhotoLibrary.load(id: id, pixels: pixels, fill: fill) { image = $0 }
        missing = request == nil
    }

    private func cancel() {
        if let request { PhotoLibrary.images.cancelImageRequest(request) }
        request = nil
    }
}

/// 사진 접근이 모두 허용되지 않았을 때의 안내. 화면마다 같은 모양과 문구를 쓴다.
/// - 거부: 원인과 "설정 열기"
/// - 일부만 허용: 고른 사진만 보이고 그 사진에서만 사람을 찾는다는 것, "사진 더 고르기"와 "설정"
struct AccessBanner: View {
    @ObservedObject private var access = PhotoAccess.shared

    var body: some View {
        switch access.status {
        case .denied, .restricted:
            banner("사진 접근이 꺼져 있어요. 설정에서 허용하면 앨범의 사진이 보여요.") {
                Button("설정 열기") { PhotoAccess.openSettings() }
            }
        case .limited where Self.hidesLimitedNotice:
            EmptyView()
        case .limited:
            banner("일부 사진만 허용되어 있어요. 고른 사진만 보이고, 그 사진에서만 사람을 찾아요.") {
                Button("사진 더 고르기") { PhotoAccess.presentLimitedPicker() }
                    .accessibilityIdentifier("people-reselect")
                Button("모두 허용") { PhotoAccess.openSettings() }
            }
        default:
            EmptyView()
        }
    }

    /// 스크린샷 캡처용: "일부만 허용" 안내만 숨긴다(권한·분석 범위는 그대로). DEBUG 빌드에서 `-hideLimitedAccessNotice YES`로 켠다.
    /// 출시 빌드에서는 언제나 false다. 방법은 `docs/design/screenshot-capture-without-spare-device.md`.
    static let hideLimitedNoticeKey = "hideLimitedAccessNotice"
    static var hidesLimitedNotice: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: hideLimitedNoticeKey)
        #else
        false
        #endif
    }

    private func banner(_ message: String, @ViewBuilder actions: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(message).font(.footnote)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            HStack(spacing: 16) { actions() }
                .font(.footnote.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 20)
        .accessibilityElement(children: .contain)
    }
}

extension PhotoAccess {
    static func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    /// "일부만 허용"일 때 사진을 더 고르는 시스템 화면. 맨 위에 떠 있는 화면에서 띄운다.
    static func presentLimitedPicker() {
        guard let root = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController }).first
        else { return }
        var top = root
        while let next = top.presentedViewController { top = next }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top)
    }
}

extension UIImage {
    /// 메모리에서 차지하는 대략의 바이트. 캐시 한도를 바이트로 잡을 때 쓴다.
    var byteCost: Int {
        if let cg = cgImage { return cg.bytesPerRow * cg.height }
        return Int(size.width * scale * size.height * scale * 4)
    }
}
