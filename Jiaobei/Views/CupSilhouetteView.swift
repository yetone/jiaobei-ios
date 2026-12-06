import SwiftUI

/// 极简月牙筊杯几何剪影：直接呼应左侧 3D 红木月牙的平（原木色）/ 凸（朱红漆面）两面形态
struct CupSilhouetteView: View {
    let face: CupFace?
    let isActive: Bool
    var size: CGSize = CGSize(width: 44, height: 22)

    private let woodFlatFill = Color(red: 0.76, green: 0.54, blue: 0.34)
    private let lacquerRedFill = Color(red: 0.66, green: 0.16, blue: 0.14)

    var body: some View {
        ZStack {
            switch face {
            case .flatUp:
                // 平面朝上（阳面）：顶部平直，底部饱满圆弧
                CrescentArchShape(flatOnTop: true)
                    .fill(woodFlatFill)
                    .overlay(
                        CrescentArchShape(flatOnTop: true)
                            .stroke(lacquerRedFill.opacity(0.75), lineWidth: 1.4)
                    )
            case .convexUp:
                // 凸面朝上（阴面）：顶部朱红拱背，底部平直
                CrescentArchShape(flatOnTop: false)
                    .fill(lacquerRedFill)
            case .standing:
                // 立筊：竖直侧立
                CrescentArchShape(flatOnTop: true)
                    .fill(lacquerRedFill)
                    .rotationEffect(.degrees(90))
                    .scaleEffect(0.78)
            case nil:
                // 待抛 / 未抛：细腻虚线轮廓
                CrescentArchShape(flatOnTop: true)
                    .stroke(
                        isActive ? Color(.label).opacity(0.65) : Color(.tertiaryLabel),
                        style: StrokeStyle(lineWidth: 1.35, lineCap: .round, dash: isActive ? [] : [3.5, 3.5])
                    )
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

private struct CrescentArchShape: Shape {
    let flatOnTop: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        let insetX = w * 0.04
        let left = insetX
        let right = w - insetX

        if flatOnTop {
            let yTop = h * 0.22
            let yBot = h * 0.94
            path.move(to: CGPoint(x: left, y: yTop))
            path.addLine(to: CGPoint(x: right, y: yTop))
            path.addQuadCurve(
                to: CGPoint(x: left, y: yTop),
                control: CGPoint(x: w * 0.5, y: yBot * 1.42)
            )
            path.closeSubpath()
        } else {
            let yBot = h * 0.80
            let yTop = h * 0.06
            path.move(to: CGPoint(x: left, y: yBot))
            path.addQuadCurve(
                to: CGPoint(x: right, y: yBot),
                control: CGPoint(x: w * 0.5, y: yTop - h * 0.36)
            )
            path.addLine(to: CGPoint(x: left, y: yBot))
            path.closeSubpath()
        }
        return path
    }
}
