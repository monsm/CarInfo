import SwiftUI

struct MapWallpaperLayer: View {
    let image: UIImage?
    let position: Double
    // Round 5 arbitration：全项目没有任何地方响应"减弱动态效果"系统设置，
    // 却大量使用自定义视差/3D翻转/弹簧动画；这里是审计证据里明确点名的一处
    // ——背景图跟随页面滑动做视差位移。开启减弱动态后直接禁用位移，背景图
    // 保持静止，不再跟手指滑动视差晃动。
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            let w = max(1, g.size.width)
            let h = max(1, g.size.height)
            let drawn = Self.coverWidth(of: image, in: CGSize(width: w, height: h))
            let travel = max(0, drawn - w)
            let effectiveTravel = reduceMotion ? 0 : travel
            ZStack(alignment: .leading) {
                TokensPalette.canvas
                if let img = image {
                    Image(uiImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: drawn, height: h)
                        .clipped()
                        .offset(x: -CGFloat(min(1, max(0, position))) * effectiveTravel)
                }
            }
            .frame(width: w, height: h, alignment: .leading)
            .clipped()
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    static func coverWidth(of image: UIImage?, in size: CGSize) -> CGFloat {
        guard let img = image, img.size.width > 0, img.size.height > 0 else { return size.width }
        let ar = img.size.width / img.size.height
        return max(size.width, size.height * ar)
    }
}
