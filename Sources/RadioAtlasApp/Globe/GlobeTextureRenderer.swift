import Foundation
import AppKit
import CoreGraphics
import SceneKit
import RadioAtlasCore

/// Generates high-resolution Natural Earth sphere textures and crisp 3D SceneKit vector overlays.
@MainActor
public final class GlobeTextureRenderer {
    public static let textureWidth = 4096
    public static let textureHeight = 2048

    private var cachedBaseIsLight: Bool?
    private var cachedBaseImage: CGImage?

    public init() {}

    /// Builds or reuses the base Natural Earth diffuse texture and composites any active country highlight.
    public func earthTexture(
        countries: [CountryFeature],
        activeCountryCode: String,
        theme: AtlasTheme
    ) -> CGImage? {
        let base: CGImage
        if cachedBaseIsLight == theme.isLight, let existing = cachedBaseImage {
            base = existing
        } else if let rendered = renderBaseTexture(countries: countries, theme: theme) {
            cachedBaseIsLight = theme.isLight
            cachedBaseImage = rendered
            base = rendered
        } else {
            return nil
        }

        let upperCode = activeCountryCode.uppercased()
        guard !upperCode.isEmpty,
              let activeFeature = countries.first(where: { $0.code == upperCode }) else {
            return base
        }

        return compositeActiveCountry(base: base, feature: activeFeature, theme: theme) ?? base
    }

    private func renderBaseTexture(countries: [CountryFeature], theme: AtlasTheme) -> CGImage? {
        let width = Self.textureWidth
        let height = Self.textureHeight
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        // Fill ocean sphere base color.
        ctx.setFillColor(theme.mapSphereNS.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Subtle polar ocean depth gradient for subtle atmospheric richness.
        let landFill = theme.mapLandNS.withAlphaComponent(0.92).cgColor
        let borderStroke = theme.mapOutlineNS.withAlphaComponent(0.36).cgColor

        ctx.setFillColor(landFill)
        ctx.setStrokeColor(borderStroke)
        ctx.setLineWidth(1.2)
        ctx.setLineJoin(.round)

        for country in countries {
            for polygon in country.polygons {
                drawPolygon(polygon, in: ctx, width: CGFloat(width), height: CGFloat(height))
                ctx.drawPath(using: .fillStroke)
            }
        }

        return ctx.makeImage()
    }

    private func compositeActiveCountry(
        base: CGImage,
        feature: CountryFeature,
        theme: AtlasTheme
    ) -> CGImage? {
        let width = base.width
        let height = base.height
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.draw(base, in: CGRect(x: 0, y: 0, width: width, height: height))

        let activeFill = theme.accentNS.withAlphaComponent(0.38).cgColor
        let activeStroke = theme.accentNS.withAlphaComponent(0.95).cgColor
        ctx.setFillColor(activeFill)
        ctx.setStrokeColor(activeStroke)
        ctx.setLineWidth(2.6)
        ctx.setLineJoin(.round)

        for polygon in feature.polygons {
            drawPolygon(polygon, in: ctx, width: CGFloat(width), height: CGFloat(height))
            ctx.drawPath(using: .fillStroke)
        }

        return ctx.makeImage()
    }

    /// Equirectangular projection matching SCNSphere UV mapping:
    /// For SCNSphere, u = 0.5 + lon / 360 (so lon = 0 maps to +Z center of sphere when rotated by -90 deg around Y),
    /// and CGContext origin is bottom-left (y = 0 is South Pole -90, y = height is North Pole +90).
    private func drawPolygon(_ polygon: CountryPolygon, in ctx: CGContext, width: CGFloat, height: CGFloat) {
        addRing(polygon.exterior, to: ctx, width: width, height: height)
        for hole in polygon.holes {
            addRing(hole, to: ctx, width: width, height: height)
        }
    }

    private func addRing(_ ring: [LonLatPoint], to ctx: CGContext, width: CGFloat, height: CGFloat) {
        guard ring.count >= 3 else { return }
        ctx.beginPath()
        var started = false
        var prevLon = ring[0].longitude

        for pt in ring {
            let x = CGFloat((pt.longitude + 180.0) / 360.0) * width
            let y = CGFloat((pt.latitude + 90.0) / 180.0) * height
            if !started || abs(pt.longitude - prevLon) > 180.0 {
                ctx.move(to: CGPoint(x: x, y: y))
                started = true
            } else {
                ctx.addLine(to: CGPoint(x: x, y: y))
            }
            prevLon = pt.longitude
        }
        ctx.closePath()
    }

    // MARK: - 3D Vector Overlays (Sharp at up to 24x Zoom)

    /// Creates a crisp 3D graticule line mesh (parallels every 30 deg, meridians every 30 deg).
    public static func buildGraticuleGeometry(radius: Float = 1.0012, color: NSColor) -> SCNGeometry {
        var vertices: [SCNVector3] = []
        var indices: [UInt32] = []

        func appendPolyline(_ points: [(Double, Double)]) {
            guard points.count >= 2 else { return }
            let baseIndex = UInt32(vertices.count)
            for (lat, lon) in points {
                let p = GlobeMath.spherePosition(latitude: lat, longitude: lon, radius: radius)
                vertices.append(SCNVector3(p.x, p.y, p.z))
            }
            for i in 0..<(points.count - 1) {
                indices.append(baseIndex + UInt32(i))
                indices.append(baseIndex + UInt32(i + 1))
            }
        }

        for lat in stride(from: -60.0, through: 60.0, by: 30.0) {
            var line: [(Double, Double)] = []
            for lon in stride(from: -180.0, through: 180.0, by: 3.0) {
                line.append((lat, lon))
            }
            appendPolyline(line)
        }

        for lon in stride(from: -150.0, through: 180.0, by: 30.0) {
            var line: [(Double, Double)] = []
            for lat in stride(from: -90.0, through: 90.0, by: 3.0) {
                line.append((lat, lon))
            }
            appendPolyline(line)
        }

        let source = SCNGeometrySource(vertices: vertices)
        let element = SCNGeometryElement(indices: indices, primitiveType: .line)
        let geometry = SCNGeometry(sources: [source], elements: [element])
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = color.withAlphaComponent(0.22)
        material.writesToDepthBuffer = false
        material.colorBufferWriteMask = [.red, .green, .blue]
        geometry.materials = [material]
        return geometry
    }

    /// Creates crisp 3D country boundary lines on the sphere surface so deep zoom stays razor-sharp.
    public static func buildCountryBordersGeometry(
        countries: [CountryFeature],
        radius: Float = 1.0018,
        color: NSColor,
        alpha: CGFloat = 0.34
    ) -> SCNGeometry {
        var vertices: [SCNVector3] = []
        var indices: [UInt32] = []

        for country in countries {
            for polygon in country.polygons {
                appendRingLines(polygon.exterior, radius: radius, vertices: &vertices, indices: &indices)
            }
        }

        let source = SCNGeometrySource(vertices: vertices)
        let element = SCNGeometryElement(indices: indices, primitiveType: .line)
        let geometry = SCNGeometry(sources: [source], elements: [element])
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = color.withAlphaComponent(alpha)
        material.writesToDepthBuffer = false
        material.colorBufferWriteMask = [.red, .green, .blue]
        geometry.materials = [material]
        return geometry
    }

    /// Creates a bright accent 3D border loop around the currently selected/playing country.
    public static func buildActiveCountryOutline(
        countries: [CountryFeature],
        code: String,
        radius: Float = 1.0026,
        accent: NSColor
    ) -> SCNGeometry? {
        let upper = code.uppercased()
        guard !upper.isEmpty,
              let country = countries.first(where: { $0.code == upper }) else {
            return nil
        }

        var vertices: [SCNVector3] = []
        var indices: [UInt32] = []
        for polygon in country.polygons {
            appendRingLines(polygon.exterior, radius: radius, vertices: &vertices, indices: &indices)
        }
        guard !indices.isEmpty else { return nil }

        let source = SCNGeometrySource(vertices: vertices)
        let element = SCNGeometryElement(indices: indices, primitiveType: .line)
        let geometry = SCNGeometry(sources: [source], elements: [element])
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = accent.withAlphaComponent(0.95)
        material.writesToDepthBuffer = false
        material.colorBufferWriteMask = [.red, .green, .blue]
        geometry.materials = [material]
        return geometry
    }

    private static func appendRingLines(
        _ ring: [LonLatPoint],
        radius: Float,
        vertices: inout [SCNVector3],
        indices: inout [UInt32]
    ) {
        guard ring.count >= 2 else { return }
        let baseIndex = UInt32(vertices.count)
        for pt in ring {
            let p = GlobeMath.spherePosition(latitude: pt.latitude, longitude: pt.longitude, radius: radius)
            vertices.append(SCNVector3(p.x, p.y, p.z))
        }
        for i in 0..<(ring.count - 1) {
            indices.append(baseIndex + UInt32(i))
            indices.append(baseIndex + UInt32(i + 1))
        }
        indices.append(baseIndex + UInt32(ring.count - 1))
        indices.append(baseIndex)
    }
}
