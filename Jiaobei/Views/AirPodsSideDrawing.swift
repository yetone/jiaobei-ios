import SwiftUI

/// AirPods 侧视剪影的统一画法，按真实静置姿态摆放：
/// - 耳塞朝上：壳体背面和耳机柄躺在垫面上，稳定。
/// - 耳塞朝下：耳机不可能立在耳塞上（重心在耳塞上方，一碰就倒），
///   真实静置姿态是侧躺，耳塞斜朝下，只由耳塞边缘与耳机柄末端两点着垫。
///   这里的倾角由几何求出：同时让耳塞边缘和柄尾落在垫面上。
enum AirPodsSideDrawing {
    enum Pose {
        case tipUp
        case tipDown
    }

    // 局部坐标（单位 pt，右耳，未镜像）：壳体中心为原点，耳塞朝 -Y，耳机柄沿 +X。
    private static let headRect = CGRect(x: -15, y: -10.5, width: 30, height: 21)
    private static let tipRect = CGRect(x: -7.5, y: -16, width: 19, height: 8.5)
    private static let meshRect = CGRect(x: -3.5, y: -15, width: 11, height: 3)
    private static let stemRect = CGRect(x: 4, y: 3, width: 32, height: 6.5)

    /// 耳塞外缘（硅胶套边沿，圆角内缩）
    private static let tipRimPoints: [CGPoint] = [
        CGPoint(x: tipRect.minX + 1.5, y: tipRect.minY + 0.5),
        CGPoint(x: tipRect.maxX - 1.5, y: tipRect.minY + 0.5)
    ]
    /// 耳机柄末端
    private static let stemEndPoints: [CGPoint] = [
        CGPoint(x: stemRect.maxX - 1, y: stemRect.minY),
        CGPoint(x: stemRect.maxX - 1, y: stemRect.maxY)
    ]

    private static var outlinePoints: [CGPoint] {
        var points: [CGPoint] = []
        for i in 0..<24 {
            let a = Double(i) / 24 * 2 * .pi
            points.append(CGPoint(x: headRect.midX + cos(a) * headRect.width / 2, y: headRect.midY + sin(a) * headRect.height / 2))
        }
        points += [
            CGPoint(x: tipRect.minX, y: tipRect.maxY), CGPoint(x: tipRect.maxX, y: tipRect.maxY),
            CGPoint(x: tipRect.minX + 1.5, y: tipRect.minY), CGPoint(x: tipRect.maxX - 1.5, y: tipRect.minY),
            CGPoint(x: stemRect.minX, y: stemRect.minY), CGPoint(x: stemRect.minX, y: stemRect.maxY)
        ]
        points += stemEndPoints
        return points
    }

    /// 耳塞朝下时的静置角：在 180° 附近搜索，使耳塞边缘与柄尾同时为最低点（两点着垫）
    static let tipDownAngle: CGFloat = {
        var best: (angle: CGFloat, error: CGFloat) = (.pi, .greatestFiniteMagnitude)
        for step in -170...170 {
            let angle = CGFloat.pi + CGFloat(step) * .pi / 360
            let rimLow = tipRimPoints.map { rotate($0, angle).y }.max() ?? 0
            let stemLow = stemEndPoints.map { rotate($0, angle).y }.max() ?? 0
            let lowest = outlinePoints.map { rotate($0, angle).y }.max() ?? 0
            // 两个支点都必须贴近最低点，且没有别的部位更低
            let error = abs(rimLow - stemLow) + (lowest - max(rimLow, stemLow))
            if error < best.error - 0.01 || (abs(error - best.error) <= 0.01 && abs(angle - .pi) < abs(best.angle - .pi)) {
                best = (angle, error)
            }
        }
        return best.angle
    }()

    struct Placement {
        /// 出音网中心（画布坐标），用于画声波
        var meshCenter: CGPoint
        /// 耳塞朝向（画布坐标单位向量）
        var tipDirection: CGVector
        /// 壳体中心（画布坐标），用于标注 L / R
        var headCenter: CGPoint
        /// 着垫点（画布坐标）
        var contactPoints: [CGPoint]
    }

    /// 计算在画布中的摆放（mirrored = 左耳，柄朝左）
    static func placement(pose: Pose, centerX: CGFloat, surfaceY: CGFloat, mirrored: Bool, scale: CGFloat) -> (offset: CGPoint, angle: CGFloat, mirror: CGFloat, info: Placement) {
        let angle: CGFloat = pose == .tipUp ? 0 : tipDownAngle
        let mirror: CGFloat = mirrored ? -1 : 1
        func local(_ p: CGPoint) -> CGPoint {
            let r = rotate(p, angle)
            return CGPoint(x: r.x * scale * mirror, y: r.y * scale)
        }
        let all = outlinePoints.map(local)
        let minX = all.map(\.x).min() ?? 0
        let maxX = all.map(\.x).max() ?? 0
        let maxY = all.map(\.y).max() ?? 0
        let offset = CGPoint(x: centerX - (minX + maxX) / 2, y: surfaceY - maxY)
        func canvas(_ p: CGPoint) -> CGPoint {
            let l = local(p)
            return CGPoint(x: l.x + offset.x, y: l.y + offset.y)
        }
        let mesh = canvas(CGPoint(x: meshRect.midX, y: meshRect.minY))
        let tipBase = canvas(CGPoint(x: meshRect.midX, y: 0))
        let dx = mesh.x - tipBase.x
        let dy = mesh.y - tipBase.y
        let len = max(0.001, sqrt(dx * dx + dy * dy))
        let contacts: [CGPoint]
        switch pose {
        case .tipUp:
            contacts = [canvas(CGPoint(x: headRect.midX, y: headRect.maxY)), canvas(stemEndPoints[1])]
        case .tipDown:
            contacts = [canvas(tipRimPoints.max { rotate($0, angle).y < rotate($1, angle).y }!),
                        canvas(stemEndPoints.max { rotate($0, angle).y < rotate($1, angle).y }!)]
        }
        return (offset, angle, mirror, Placement(
            meshCenter: mesh,
            tipDirection: CGVector(dx: dx / len, dy: dy / len),
            headCenter: canvas(.zero),
            contactPoints: contacts
        ))
    }

    /// 画一只耳机，返回摆放信息
    @discardableResult
    static func draw(
        in context: inout GraphicsContext,
        pose: Pose,
        centerX: CGFloat,
        surfaceY: CGFloat,
        mirrored: Bool,
        scale: CGFloat = 1,
        colorScheme: ColorScheme,
        label: String? = nil
    ) -> Placement {
        let (offset, angle, mirror, info) = placement(pose: pose, centerX: centerX, surfaceY: surfaceY, mirrored: mirrored, scale: scale)
        let shellFill = colorScheme == .dark ? Color(white: 0.92) : Color.white
        let shellStroke = colorScheme == .dark ? Color.white.opacity(0.55) : Color.black.opacity(0.28)
        let tipFill = colorScheme == .dark ? Color(white: 0.78) : Color(white: 0.90)
        let meshColor = Color(red: 0.16, green: 0.16, blue: 0.18)

        // 着垫阴影
        let xs = info.contactPoints.map(\.x)
        if let lo = xs.min(), let hi = xs.max() {
            let shadow = CGRect(x: lo - 6 * scale, y: surfaceY - 2 * scale, width: hi - lo + 12 * scale, height: 4 * scale)
            context.fill(Path(ellipseIn: shadow), with: .color(Color.black.opacity(colorScheme == .dark ? 0.35 : 0.12)))
        }

        context.drawLayer { layer in
            layer.translateBy(x: offset.x, y: offset.y)
            layer.scaleBy(x: scale * mirror, y: scale)
            layer.rotate(by: .radians(Double(angle)))

            let stem = Path(roundedRect: stemRect, cornerRadius: stemRect.height / 2)
            layer.fill(stem, with: .color(shellFill))
            layer.stroke(stem, with: .color(shellStroke), lineWidth: 1.1)

            let tip = Path(roundedRect: tipRect, cornerRadius: 4)
            layer.fill(tip, with: .color(tipFill))
            layer.stroke(tip, with: .color(shellStroke), lineWidth: 1.0)
            layer.fill(Path(roundedRect: meshRect, cornerRadius: 1.5), with: .color(meshColor))

            let head = Path(roundedRect: headRect, cornerRadius: headRect.height * 0.48)
            layer.fill(head, with: .color(shellFill))
            layer.stroke(head, with: .color(shellStroke), lineWidth: 1.2)
        }

        if let label {
            context.draw(
                Text(label).font(.system(size: 9 * scale, weight: .bold)).foregroundStyle(Color.black.opacity(0.65)),
                at: info.headCenter
            )
        }
        return info
    }

    private static func rotate(_ p: CGPoint, _ angle: CGFloat) -> CGPoint {
        CGPoint(x: p.x * cos(angle) - p.y * sin(angle), y: p.x * sin(angle) + p.y * cos(angle))
    }
}
