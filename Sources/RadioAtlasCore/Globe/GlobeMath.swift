import Foundation
import simd

public struct ProjectedPoint: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let z: Double

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }
}

public struct ScreenPosition: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let depth: Double

    public init(x: Double, y: Double, depth: Double) {
        self.x = x
        self.y = y
        self.depth = depth
    }
}

public struct KineticVelocity: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let active: Bool

    public init(x: Double, y: Double, active: Bool) {
        self.x = x
        self.y = y
        self.active = active
    }
}

public struct KineticRotationState: Equatable, Sendable {
    public var longitude: Double
    public var latitude: Double
    public var velocityX: Double
    public var velocityY: Double
    public var active: Bool

    public init(
        longitude: Double,
        latitude: Double,
        velocityX: Double,
        velocityY: Double,
        active: Bool = true
    ) {
        self.longitude = longitude
        self.latitude = latitude
        self.velocityX = velocityX
        self.velocityY = velocityY
        self.active = active
    }
}

public struct KineticConfig: Equatable, Sendable {
    public let deceleration: Double
    public let scale: Double
    public let longitudeSensitivity: Double
    public let latitudeSensitivity: Double
    public let minimumLatitude: Double
    public let maximumLatitude: Double

    public static let defaultLaunchSpeed: Double = 120
    public static let defaultMaximumSpeed: Double = 2400
    public static let defaultDeceleration: Double = 1800
    public static let defaultLongitudeSensitivity: Double = 0.22
    public static let defaultLatitudeSensitivity: Double = 0.18
    public static let defaultMinimumScale: Double = 0.72
    public static let defaultMaximumScale: Double = 24.0
    public static let defaultStationHitRadius: Double = 12.0

    public init(
        deceleration: Double = KineticConfig.defaultDeceleration,
        scale: Double = 1.0,
        longitudeSensitivity: Double = KineticConfig.defaultLongitudeSensitivity,
        latitudeSensitivity: Double = KineticConfig.defaultLatitudeSensitivity,
        minimumLatitude: Double = -78.0,
        maximumLatitude: Double = 78.0
    ) {
        self.deceleration = deceleration
        self.scale = scale
        self.longitudeSensitivity = longitudeSensitivity
        self.latitudeSensitivity = latitudeSensitivity
        self.minimumLatitude = minimumLatitude
        self.maximumLatitude = maximumLatitude
    }
}

/// Pure mathematical functions faithfully mirroring original/RadioModel.js and original/Globe.qml.
public enum GlobeMath {
    private static let degToRad = Double.pi / 180.0
    private static let radToDeg = 180.0 / Double.pi

    public static func clamp(_ value: Double, min minimum: Double, max maximum: Double) -> Double {
        Swift.max(minimum, Swift.min(maximum, value))
    }

    public static func wrapLongitude(_ value: Double) -> Double {
        var wrapped = (value + 180.0).truncatingRemainder(dividingBy: 360.0)
        if wrapped < 0 { wrapped += 360.0 }
        return wrapped - 180.0
    }

    /// Shortest angular delta in degrees from `from` to `to` within [-180, 180].
    public static func shortestLongitudeDelta(from: Double, to: Double) -> Double {
        wrapLongitude(to - from)
    }

    /// Unit-sphere Cartesian coordinates matching SceneKit convention:
    /// +Y = North Pole, +Z = (lat=0, lon=0), +X = (lat=0, lon=+90E).
    public static func spherePosition(latitude: Double, longitude: Double, radius: Float = 1.0) -> SIMD3<Float> {
        let phi = latitude * degToRad
        let lambda = longitude * degToRad
        let cosPhi = cos(phi)
        let x = Float(cosPhi * sin(lambda)) * radius
        let y = Float(sin(phi)) * radius
        let z = Float(cosPhi * cos(lambda)) * radius
        return SIMD3<Float>(x, y, z)
    }

    /// Orthographic projection matching RadioModel.project.
    public static func project(
        latitude: Double,
        longitude: Double,
        centreLatitude: Double,
        centreLongitude: Double
    ) -> ProjectedPoint {
        let phi = latitude * degToRad
        let lambda = wrapLongitude(longitude - centreLongitude) * degToRad
        let phi0 = centreLatitude * degToRad
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)
        let cosPhi0 = cos(phi0)
        let sinPhi0 = sin(phi0)

        return ProjectedPoint(
            x: cosPhi * sin(lambda),
            y: cosPhi0 * sinPhi - sinPhi0 * cosPhi * cos(lambda),
            z: sinPhi0 * sinPhi + cosPhi0 * cosPhi * cos(lambda)
        )
    }

    /// Inverse orthographic projection matching RadioModel.unproject.
    public static func unproject(
        normalizedX x: Double,
        normalizedY y: Double,
        centreLatitude: Double,
        centreLongitude: Double
    ) -> GeoCoordinate? {
        let rho2 = x * x + y * y
        guard rho2 <= 1.0 else { return nil }

        let z = sqrt(max(0.0, 1.0 - rho2))
        let phi0 = centreLatitude * degToRad
        let cosPhi0 = cos(phi0)
        let sinPhi0 = sin(phi0)
        let latRad = asin(clamp(y * cosPhi0 + z * sinPhi0, min: -1.0, max: 1.0))
        let lonRad = centreLongitude * degToRad + atan2(x, z * cosPhi0 - y * sinPhi0)

        return GeoCoordinate(
            latitude: latRad * radToDeg,
            longitude: wrapLongitude(lonRad * radToDeg)
        )
    }

    public static func globeRadius(width: Double, height: Double, scale: Double) -> Double {
        min(width, height) * 0.44 * scale
    }

    public static func stationPosition(
        _ station: Station,
        width: Double,
        height: Double,
        scale: Double,
        centreLatitude: Double,
        centreLongitude: Double
    ) -> ScreenPosition? {
        guard let coord = station.coordinate else { return nil }
        let pt = project(
            latitude: coord.latitude,
            longitude: coord.longitude,
            centreLatitude: centreLatitude,
            centreLongitude: centreLongitude
        )
        guard pt.z >= 0 else { return nil }
        let r = globeRadius(width: width, height: height, scale: scale)
        return ScreenPosition(
            x: width / 2.0 + pt.x * r,
            y: height / 2.0 - pt.y * r,
            depth: pt.z
        )
    }

    public static func nearestVisibleStation(
        in stations: [Station],
        centreLatitude: Double,
        centreLongitude: Double,
        excludedUUID: String = "",
        width: Double,
        height: Double,
        scale: Double
    ) -> Station? {
        let constrain = width.isFinite && width > 0 && height.isFinite && height > 0 && scale.isFinite && scale > 0
        let radius = constrain ? globeRadius(width: width, height: height, scale: scale) : 0

        var nearest: Station?
        var nearestDepth = -Double.infinity
        var preferred: Station?
        var preferredDepth = -Double.infinity

        for station in stations {
            guard let coord = station.coordinate else { continue }
            let pt = project(
                latitude: coord.latitude,
                longitude: coord.longitude,
                centreLatitude: centreLatitude,
                centreLongitude: centreLongitude
            )
            guard pt.z.isFinite && pt.z >= 0 else { continue }
            if constrain {
                let sx = width / 2.0 + pt.x * radius
                let sy = height / 2.0 - pt.y * radius
                if sx < 0 || sx > width || sy < 0 || sy > height { continue }
            }
            if pt.z > nearestDepth {
                nearest = station
                nearestDepth = pt.z
            }
            if station.uuid != excludedUUID && pt.z > preferredDepth {
                preferred = station
                preferredDepth = pt.z
            }
        }
        return preferred ?? nearest
    }

    public static func stationAt(
        in stations: [Station],
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        scale: Double,
        centreLatitude: Double,
        centreLongitude: Double,
        hitRadius: Double = KineticConfig.defaultStationHitRadius
    ) -> Station? {
        var nearest: Station?
        var nearestDistSq = hitRadius * hitRadius

        for station in stations {
            guard let pos = stationPosition(
                station,
                width: width,
                height: height,
                scale: scale,
                centreLatitude: centreLatitude,
                centreLongitude: centreLongitude
            ) else { continue }
            let dx = pos.x - x
            let dy = pos.y - y
            let distSq = dx * dx + dy * dy
            if distSq <= nearestDistSq {
                nearest = station
                nearestDistSq = distSq
            }
        }
        return nearest
    }

    // MARK: - Kinetic Physics

    public static func kineticLaunchVelocity(
        x: Double,
        y: Double,
        minimumSpeed: Double = KineticConfig.defaultLaunchSpeed,
        maximumSpeed: Double = KineticConfig.defaultMaximumSpeed
    ) -> KineticVelocity {
        guard x.isFinite, y.isFinite, maximumSpeed.isFinite, maximumSpeed > 0 else {
            return KineticVelocity(x: 0, y: 0, active: false)
        }
        let speed = hypot(x, y)
        guard speed.isFinite && speed > 0 else {
            return KineticVelocity(x: 0, y: 0, active: false)
        }
        let limitedX: Double
        let limitedY: Double
        let limitedSpeed: Double
        if speed > maximumSpeed {
            let ratio = maximumSpeed / speed
            limitedX = x * ratio
            limitedY = y * ratio
            limitedSpeed = maximumSpeed
        } else {
            limitedX = x
            limitedY = y
            limitedSpeed = speed
        }
        let threshold = max(0, minimumSpeed)
        guard limitedSpeed >= threshold else {
            return KineticVelocity(x: 0, y: 0, active: false)
        }
        return KineticVelocity(x: limitedX, y: limitedY, active: true)
    }

    public static func advanceKineticRotation(
        _ state: KineticRotationState,
        elapsedSeconds: Double,
        config: KineticConfig = KineticConfig()
    ) -> KineticRotationState {
        let speed = hypot(state.velocityX, state.velocityY)
        guard speed.isFinite, speed > 0, elapsedSeconds.isFinite, elapsedSeconds > 0 else {
            return KineticRotationState(
                longitude: wrapLongitude(state.longitude),
                latitude: state.latitude,
                velocityX: state.velocityX,
                velocityY: state.velocityY,
                active: speed > 0
            )
        }

        let decel = max(0, config.deceleration)
        let activeTime = decel > 0 ? min(elapsedSeconds, speed / decel) : elapsedSeconds
        let nextSpeed = max(0, speed - decel * activeTime)
        let distance = (speed + nextSpeed) * activeTime / 2.0
        let dirX = state.velocityX / speed
        let dirY = state.velocityY / speed
        let deltaX = dirX * distance
        let deltaY = dirY * distance
        let scale = config.scale > 0 ? config.scale : 1.0

        let nextLon = wrapLongitude(state.longitude - deltaX * config.longitudeSensitivity / scale)
        let nextLat = clamp(
            state.latitude + deltaY * config.latitudeSensitivity / scale,
            min: config.minimumLatitude,
            max: config.maximumLatitude
        )
        let nextVX = dirX * nextSpeed
        var nextVY = dirY * nextSpeed
        if (nextLat >= config.maximumLatitude && nextVY > 0) ||
            (nextLat <= config.minimumLatitude && nextVY < 0) {
            nextVY = 0
        }
        let remainingSpeed = hypot(nextVX, nextVY)
        return KineticRotationState(
            longitude: nextLon,
            latitude: nextLat,
            velocityX: nextVX,
            velocityY: nextVY,
            active: remainingSpeed > 1e-9
        )
    }

    // MARK: - Polygon Hit-Testing & Deterministic Country Fallback

    public static func pointInRing(longitude: Double, latitude: Double, ring: [LonLatPoint]) -> Bool {
        guard ring.count >= 3 else { return false }
        var inside = false
        var j = ring.count - 1
        for i in 0..<ring.count {
            let xi = ring[i].longitude
            let yi = ring[i].latitude
            let xj = ring[j].longitude
            let yj = ring[j].latitude
            let denom = (yj - yi)
            let safeDenom = denom == 0 ? 1e-12 : denom
            if (yi > latitude) != (yj > latitude) &&
                longitude < (xj - xi) * (latitude - yi) / safeDenom + xi {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    public static func pointInPolygon(longitude: Double, latitude: Double, polygon: CountryPolygon) -> Bool {
        guard pointInRing(longitude: longitude, latitude: latitude, ring: polygon.exterior) else {
            return false
        }
        for hole in polygon.holes {
            if pointInRing(longitude: longitude, latitude: latitude, ring: hole) {
                return false
            }
        }
        return true
    }

    public static func countryAt(
        features: [CountryFeature],
        latitude: Double,
        longitude: Double
    ) -> CountryFeature? {
        for feature in features {
            for polygon in feature.polygons {
                if pointInPolygon(longitude: longitude, latitude: latitude, polygon: polygon) {
                    return feature
                }
            }
        }
        return nil
    }

    public static func countryCentre(features: [CountryFeature], code: String) -> GeoCoordinate? {
        let wanted = code.uppercased()
        guard let feature = features.first(where: { $0.code == wanted }) else { return nil }

        var bestArea = 0.0
        var bestCoord: GeoCoordinate?

        for polygon in feature.polygons {
            let unwrapped = unwrapRing(polygon.exterior)
            guard unwrapped.count >= 3 else { continue }
            var crossSum = 0.0
            var lonSum = 0.0
            var latSum = 0.0
            var prev = unwrapped.count - 1
            for idx in 0..<unwrapped.count {
                let first = unwrapped[prev]
                let second = unwrapped[idx]
                let cross = first.longitude * second.latitude - second.longitude * first.latitude
                crossSum += cross
                lonSum += (first.longitude + second.longitude) * cross
                latSum += (first.latitude + second.latitude) * cross
                prev = idx
            }
            let area = abs(crossSum)
            guard area >= 1e-9, area > bestArea else { continue }
            bestArea = area
            let lat = clamp(latSum / (3.0 * crossSum), min: -90.0, max: 90.0)
            let lon = wrapLongitude(lonSum / (3.0 * crossSum))
            bestCoord = GeoCoordinate(latitude: lat, longitude: lon)
        }
        return bestCoord
    }

    /// Deterministic FNV-1a + LCG point inside the country's largest polygon, matching RadioModel.js.
    public static func estimatedCountryLocation(
        features: [CountryFeature],
        code: String,
        key: String
    ) -> GeoCoordinate? {
        let wanted = code.uppercased()
        guard !wanted.isEmpty,
              let feature = features.first(where: { $0.code == wanted }) else {
            return nil
        }

        var bestPolygon: CountryPolygon?
        var bestArea = 0.0
        for polygon in feature.polygons {
            let unwrapped = unwrapRing(polygon.exterior)
            guard unwrapped.count >= 3 else { continue }
            var area = 0.0
            var prev = unwrapped.count - 1
            for idx in 0..<unwrapped.count {
                area += unwrapped[prev].longitude * unwrapped[idx].latitude
                    - unwrapped[idx].longitude * unwrapped[prev].latitude
                prev = idx
            }
            let absArea = abs(area)
            if absArea > bestArea {
                bestArea = absArea
                bestPolygon = CountryPolygon(exterior: unwrapped, holes: polygon.holes)
            }
        }
        guard let regionPolygon = bestPolygon else { return nil }

        var minLon = Double.infinity
        var maxLon = -Double.infinity
        var minLat = Double.infinity
        var maxLat = -Double.infinity
        for pt in regionPolygon.exterior {
            minLon = min(minLon, pt.longitude)
            maxLon = max(maxLon, pt.longitude)
            minLat = min(minLat, pt.latitude)
            maxLat = max(maxLat, pt.latitude)
        }

        var seed: UInt32 = 2166136261
        let source = key.isEmpty ? wanted : key
        for unit in source.utf16 {
            seed ^= UInt32(unit)
            seed = seed &* 16777619
        }

        func nextRandom() -> Double {
            seed = (seed &* 1664525) &+ 1013904223
            return Double(seed) / 4294967296.0
        }

        for _ in 0..<96 {
            let candLon = minLon + nextRandom() * (maxLon - minLon)
            let candLat = minLat + nextRandom() * (maxLat - minLat)
            if pointInPolygon(longitude: candLon, latitude: candLat, polygon: regionPolygon) {
                if let coord = GeoCoordinate(latitude: candLat, longitude: wrapLongitude(candLon)) {
                    return coord
                }
            }
        }
        return countryCentre(features: features, code: wanted)
    }

    private static func unwrapRing(_ ring: [LonLatPoint]) -> [LonLatPoint] {
        guard let first = ring.first else { return [] }
        var points: [LonLatPoint] = []
        points.reserveCapacity(ring.count)
        var prevLon = first.longitude
        for pt in ring {
            var lon = pt.longitude
            if !points.isEmpty {
                while lon - prevLon > 180.0 { lon -= 360.0 }
                while lon - prevLon < -180.0 { lon += 360.0 }
            }
            points.append(LonLatPoint(longitude: lon, latitude: pt.latitude))
            prevLon = lon
        }
        return points
    }
}
