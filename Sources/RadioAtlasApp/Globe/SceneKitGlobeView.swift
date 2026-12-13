import SwiftUI
import AppKit
import SceneKit
import QuartzCore
import RadioAtlasCore

/// Camera command issued from outside the globe (e.g. station focus, zoom buttons).
public struct GlobeCommand: Equatable {
    public enum Kind: Equatable {
        case focusCoordinate(latitude: Double, longitude: Double)
        case zoomIn
        case zoomOut
        case resetView
    }
    public let id: UUID
    public let kind: Kind

    public init(_ kind: Kind) {
        self.id = UUID()
        self.kind = kind
    }
}

public struct GlobeViewportStatus: Equatable {
    public var canZoomIn: Bool = true
    public var canZoomOut: Bool = true
    public var hoveredStation: Station?
    public var hoverPoint: CGPoint = .zero
    public var highlightedStation: Station?
    public var highlightPoint: CGPoint = .zero
    public var isInteracting: Bool = false
}

public struct SceneKitGlobeView: NSViewRepresentable {
    public let countries: [CountryFeature]
    public let stations: [Station]
    public let selectedStation: Station?
    public let isPlayingSelected: Bool
    public let activeCountryCode: String
    public let theme: AtlasTheme
    public let command: GlobeCommand?

    public let onStationActivated: (Station) -> Void
    public let onCountryActivated: (String, String) -> Void
    public let onInteractionStarted: () -> Void
    public let onStatusChanged: (GlobeViewportStatus) -> Void

    public init(
        countries: [CountryFeature],
        stations: [Station],
        selectedStation: Station?,
        isPlayingSelected: Bool,
        activeCountryCode: String,
        theme: AtlasTheme,
        command: GlobeCommand?,
        onStationActivated: @escaping (Station) -> Void,
        onCountryActivated: @escaping (String, String) -> Void,
        onInteractionStarted: @escaping () -> Void,
        onStatusChanged: @escaping (GlobeViewportStatus) -> Void
    ) {
        self.countries = countries
        self.stations = stations
        self.selectedStation = selectedStation
        self.isPlayingSelected = isPlayingSelected
        self.activeCountryCode = activeCountryCode
        self.theme = theme
        self.command = command
        self.onStationActivated = onStationActivated
        self.onCountryActivated = onCountryActivated
        self.onInteractionStarted = onInteractionStarted
        self.onStatusChanged = onStatusChanged
    }

    public func makeNSView(context: Context) -> GlobeContainerView {
        let view = GlobeContainerView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        view.onStationActivated = onStationActivated
        view.onCountryActivated = onCountryActivated
        view.onInteractionStarted = onInteractionStarted
        view.onStatusChanged = onStatusChanged
        view.update(
            countries: countries,
            stations: stations,
            selectedStation: selectedStation,
            isPlayingSelected: isPlayingSelected,
            activeCountryCode: activeCountryCode,
            theme: theme
        )
        return view
    }

    public func updateNSView(_ nsView: GlobeContainerView, context: Context) {
        nsView.onStationActivated = onStationActivated
        nsView.onCountryActivated = onCountryActivated
        nsView.onInteractionStarted = onInteractionStarted
        nsView.onStatusChanged = onStatusChanged
        nsView.update(
            countries: countries,
            stations: stations,
            selectedStation: selectedStation,
            isPlayingSelected: isPlayingSelected,
            activeCountryCode: activeCountryCode,
            theme: theme
        )
        if let command, context.coordinator.lastCommandID != command.id {
            context.coordinator.lastCommandID = command.id
            nsView.applyCommand(command)
        }
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public final class Coordinator {
        var lastCommandID: UUID?
    }
}

/// Precomputed unit-sphere station coordinates for O(N) pointer hit-testing (no per-frame rendering work).
private struct HitTestStation {
    let station: Station
    let worldX: Double
    let worldY: Double
    let worldZ: Double
}

/// Hardware-accelerated Metal SceneKit 3D Earth with zero-lag GPU-batched station markers on globeRootNode.
@MainActor
public final class GlobeContainerView: NSView {
    public var onStationActivated: ((Station) -> Void)?
    public var onCountryActivated: ((String, String) -> Void)?
    public var onInteractionStarted: (() -> Void)?
    public var onStatusChanged: ((GlobeViewportStatus) -> Void)?

    private let scnView: SCNView
    private let scene = SCNScene()
    private let globeRootNode = SCNNode()
    private let earthNode = SCNNode()
    private var graticuleNode: SCNNode?
    private var bordersNode: SCNNode?
    private var activeOutlineNode: SCNNode?
    private var stationsNode: SCNNode?
    private var stationsMaterial: SCNMaterial?
    private var selectedMarkerNode: SCNNode?
    private var selectedMarkerMaterial: SCNMaterial?
    private var highlightedMarkerNode: SCNNode?
    private var highlightedMarkerMaterial: SCNMaterial?
    private var rimNode: SCNNode?

    private let cameraNode = SCNNode()
    private let camera = SCNCamera()
    private let keyLight = SCNLight()
    private let ambientLight = SCNLight()
    private let textureRenderer = GlobeTextureRenderer()

    // Globe view state (matches Globe.qml defaults)
    private var centreLatitude: Double = 18.0
    private var centreLongitude: Double = -20.0
    private var globeScale: Double = 1.0
    private let minimumScale: Double = KineticConfig.defaultMinimumScale
    private let maximumScale: Double = KineticConfig.defaultMaximumScale

    // Data state
    private var countries: [CountryFeature] = []
    private var stations: [Station] = []
    private var hitTestStations: [HitTestStation] = []
    private var selectedStation: Station?
    private var isPlayingSelected: Bool = false
    private var activeCountryCode: String = ""
    private var theme: AtlasTheme = .dark
    private var hasAppliedInitialTheme = false
    private var countriesLoaded = false
    private var lastTextureKey: String = ""

    // Pointer, kinetic & smooth camera transition state
    private var hoveredStation: Station?
    private var hoverPoint: CGPoint = .zero
    private var highlightedStation: Station?
    private var highlightPoint: CGPoint = .zero
    private var lastPublishedStatus: GlobeViewportStatus?

    private var isDragging = false
    private var dragMoved = false
    private var suppressNextClick = false
    private var lastDragPoint: CGPoint = .zero
    private var lastDragTime: CFTimeInterval = 0
    private var sampledVelocityX: Double = 0
    private var sampledVelocityY: Double = 0
    private var lastVelocityTime: CFTimeInterval = 0

    private var kineticState = KineticRotationState(longitude: -20, latitude: 18, velocityX: 0, velocityY: 0, active: false)
    nonisolated(unsafe) private var animationTimer: Timer?
    private var lastTickTime: CFTimeInterval = 0

    // Smooth focus & zoom transitions
    private var focusAnimation: FocusAnimation?
    private var zoomAnimation: ZoomAnimation?
    private var trackingAreaRef: NSTrackingArea?

    private struct FocusAnimation {
        let startLat: Double
        let startLon: Double
        let deltaLat: Double
        let deltaLon: Double
        let startTime: CFTimeInterval
        let duration: CFTimeInterval
    }

    private struct ZoomAnimation {
        let startScale: Double
        let targetScale: Double
        let startTime: CFTimeInterval
        let duration: CFTimeInterval
    }

    public override init(frame frameRect: NSRect) {
        self.scnView = SCNView(frame: frameRect, options: [
            SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue
        ])
        super.init(frame: frameRect)
        setupHierarchy()
        setupScene()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        animationTimer?.invalidate()
    }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    private func setupHierarchy() {
        wantsLayer = true
        layer?.backgroundColor = theme.mapBackgroundNS.cgColor

        scnView.autoresizingMask = [.width, .height]
        scnView.frame = bounds
        scnView.allowsCameraControl = false
        scnView.antialiasingMode = .multisampling4X
        scnView.backgroundColor = theme.mapBackgroundNS
        scnView.isPlaying = false
        scnView.rendersContinuously = false
        addSubview(scnView)

        let magnify = NSMagnificationGestureRecognizer(target: self, action: #selector(handleMagnify(_:)))
        addGestureRecognizer(magnify)
    }

    private func setupScene() {
        scnView.scene = scene
        scnView.backgroundColor = theme.mapBackgroundNS
        scene.background.contents = theme.mapBackgroundNS

        // Orthographic camera mathematically locked 1:1 to GlobeMath.project/unproject.
        camera.usesOrthographicProjection = true
        camera.zNear = 0.1
        camera.zFar = 20.0
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(0, 0, 5)
        scene.rootNode.addChildNode(cameraNode)
        scnView.pointOfView = cameraNode

        // Upper-left key light matching original Globe.qml off-center shading (-0.28R, -0.32R).
        let keyLightNode = SCNNode()
        keyLight.type = .directional
        keyLight.intensity = 780
        keyLight.color = NSColor(white: 1.0, alpha: 1.0)
        keyLightNode.light = keyLight
        keyLightNode.position = SCNVector3(-2.4, 2.6, 4.5)
        keyLightNode.look(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(keyLightNode)

        let ambientNode = SCNNode()
        ambientLight.type = .ambient
        ambientLight.intensity = 440
        ambientLight.color = NSColor(white: 1.0, alpha: 1.0)
        ambientNode.light = ambientLight
        scene.rootNode.addChildNode(ambientNode)

        // Earth sphere with subtle Fresnel atmospheric rim glow.
        let sphere = SCNSphere(radius: 1.0)
        sphere.segmentCount = 96
        let earthMat = SCNMaterial()
        earthMat.lightingModel = .lambert
        earthMat.roughness.contents = 0.9
        earthMat.diffuse.mipFilter = .linear
        earthMat.diffuse.minificationFilter = .linear
        earthMat.diffuse.magnificationFilter = .linear
        earthMat.diffuse.wrapS = .repeat
        earthMat.diffuse.wrapT = .clamp
        sphere.materials = [earthMat]
        earthNode.geometry = sphere
        earthNode.eulerAngles = SCNVector3(0, 0, 0)
        globeRootNode.addChildNode(earthNode)

        scene.rootNode.addChildNode(globeRootNode)

        rebuildRimRing()
        applyLightingAndBackgroundForTheme()
        applyCameraAndRotation()
    }

    public override func layout() {
        super.layout()
        scnView.frame = bounds
        applyCameraAndRotation()
        updateHighlightPosition()
        publishStatus()
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    // MARK: - Public Updates

    public func update(
        countries: [CountryFeature],
        stations: [Station],
        selectedStation: Station?,
        isPlayingSelected: Bool,
        activeCountryCode: String,
        theme: AtlasTheme
    ) {
        let countriesChanged = !countriesLoaded && !countries.isEmpty
        let stationsChanged = stations.count != self.stations.count ||
            stations.first?.uuid != self.stations.first?.uuid ||
            stations.last?.uuid != self.stations.last?.uuid
        let selectionChanged = selectedStation?.uuid != self.selectedStation?.uuid
        let playingChanged = isPlayingSelected != self.isPlayingSelected
        let countryChanged = activeCountryCode.uppercased() != self.activeCountryCode
        let themeChanged = !hasAppliedInitialTheme || theme != self.theme

        if countriesChanged {
            self.countries = countries
            self.countriesLoaded = true
        }
        if stationsChanged {
            self.stations = stations
            self.hitTestStations = Self.prepareHitTestStations(stations)
            refreshLandingHighlight()
        }
        if selectionChanged {
            self.selectedStation = selectedStation
            clearLandingHighlight()
        }
        self.isPlayingSelected = isPlayingSelected
        self.activeCountryCode = activeCountryCode.uppercased()
        self.theme = theme
        self.hasAppliedInitialTheme = true

        if themeChanged {
            applyLightingAndBackgroundForTheme()
            rebuildRimRing()
            rebuildGraticuleAndBorders()
        } else if countriesChanged {
            rebuildGraticuleAndBorders()
        }

        let textureKey = "\(theme.isLight)-\(self.activeCountryCode)-\(countriesLoaded)"
        if textureKey != lastTextureKey {
            lastTextureKey = textureKey
            updateEarthTextureAndActiveOutline()
        }

        if stationsChanged || themeChanged {
            rebuildStationCloudGeometry()
        }
        if selectionChanged || playingChanged || themeChanged || stationsChanged {
            rebuildSpecialMarkers()
        }
        if countriesChanged || stationsChanged || selectionChanged || playingChanged || countryChanged || themeChanged {
            updateMarkerScaleUniforms()
            scnView.setNeedsDisplay(scnView.bounds)
            publishStatus()
        }
    }

    public func applyCommand(_ command: GlobeCommand) {
        switch command.kind {
        case .focusCoordinate(let lat, let lon):
            animateFocus(latitude: lat, longitude: lon)
        case .zoomIn:
            animateZoom(by: 1.5)
        case .zoomOut:
            animateZoom(by: 1.0 / 1.5)
        case .resetView:
            animateFocus(latitude: 18.0, longitude: -20.0)
            animateZoom(to: 1.0)
        }
    }

    public func setCenterForTesting(latitude: Double, longitude: Double, scale: Double) {
        centreLatitude = GlobeMath.clamp(latitude, min: -78.0, max: 78.0)
        centreLongitude = GlobeMath.wrapLongitude(longitude)
        globeScale = GlobeMath.clamp(scale, min: minimumScale, max: maximumScale)
        applyCameraAndRotation()
    }

    /// Renders a single GPU Metal frame of the entire 3D scene (Earth + borders + GPU station markers).
    public func renderCompositeImage(size: CGSize) -> NSImage? {
        let oldFrame = frame
        frame = NSRect(origin: .zero, size: size)
        layoutSubtreeIfNeeded()
        applyCameraAndRotation()

        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = scene
        renderer.pointOfView = cameraNode
        let image = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)

        frame = oldFrame
        layoutSubtreeIfNeeded()
        return image
    }

    // MARK: - Scene Geometry & GPU Marker Builders

    private func applyLightingAndBackgroundForTheme() {
        layer?.backgroundColor = theme.mapBackgroundNS.cgColor
        scnView.backgroundColor = theme.mapBackgroundNS
        scene.background.contents = theme.mapBackgroundNS

        if theme.isLight {
            keyLight.intensity = 460
            ambientLight.intensity = 560
            earthNode.geometry?.firstMaterial?.shaderModifiers = nil
        } else {
            keyLight.intensity = 780
            ambientLight.intensity = 440
            earthNode.geometry?.firstMaterial?.shaderModifiers = [
                .fragment: """
                float ndotv = clamp(dot(normalize(_surface.normal), normalize(_surface.view)), 0.0, 1.0);
                float fresnel = pow(1.0 - ndotv, 3.6);
                _output.color.rgb += float3(0.20, 0.25, 0.36) * fresnel * 0.22;
                """
            ]
        }
    }

    private func rebuildRimRing() {
        rimNode?.removeFromParentNode()
        let segments = 180
        var vertices: [SCNVector3] = []
        var indices: [UInt32] = []
        vertices.reserveCapacity(segments)
        indices.reserveCapacity(segments * 2)

        let r: Float = 1.001
        for i in 0..<segments {
            let angle = (Float(i) / Float(segments)) * Float.pi * 2.0
            vertices.append(SCNVector3(cos(angle) * r, sin(angle) * r, 0))
            indices.append(UInt32(i))
            indices.append(UInt32((i + 1) % segments))
        }
        let source = SCNGeometrySource(vertices: vertices)
        let element = SCNGeometryElement(indices: indices, primitiveType: .line)
        let geo = SCNGeometry(sources: [source], elements: [element])
        let mat = SCNMaterial()
        mat.lightingModel = .constant
        mat.diffuse.contents = theme.mapOutlineNS.withAlphaComponent(0.52)
        mat.writesToDepthBuffer = false
        mat.readsFromDepthBuffer = false
        mat.colorBufferWriteMask = [.red, .green, .blue]
        geo.materials = [mat]

        let node = SCNNode(geometry: geo)
        node.position = SCNVector3(0, 0, 0)
        node.renderingOrder = 30
        scene.rootNode.addChildNode(node)
        rimNode = node
    }

    private func rebuildGraticuleAndBorders() {
        graticuleNode?.removeFromParentNode()
        let graticule = SCNNode(geometry: GlobeTextureRenderer.buildGraticuleGeometry(color: theme.mapGridNS))
        graticule.renderingOrder = 5
        globeRootNode.addChildNode(graticule)
        graticuleNode = graticule

        bordersNode?.removeFromParentNode()
        if !countries.isEmpty {
            let borders = SCNNode(geometry: GlobeTextureRenderer.buildCountryBordersGeometry(
                countries: countries,
                color: theme.mapOutlineNS,
                alpha: 0.34
            ))
            borders.renderingOrder = 6
            globeRootNode.addChildNode(borders)
            bordersNode = borders
        }
    }

    private func updateEarthTextureAndActiveOutline() {
        if let cgImage = textureRenderer.earthTexture(
            countries: countries,
            activeCountryCode: activeCountryCode,
            theme: theme
        ), let mat = earthNode.geometry?.firstMaterial {
            mat.diffuse.contents = cgImage
        }

        activeOutlineNode?.removeFromParentNode()
        if let outlineGeo = GlobeTextureRenderer.buildActiveCountryOutline(
            countries: countries,
            code: activeCountryCode,
            accent: theme.accentNS
        ) {
            let node = SCNNode(geometry: outlineGeo)
            node.renderingOrder = 8
            globeRootNode.addChildNode(node)
            activeOutlineNode = node
        } else {
            activeOutlineNode = nil
        }

        scnView.setNeedsDisplay(scnView.bounds)
    }

    /// Builds ONE single batched GPU mesh for all 5,000+ station dots on globeRootNode (0 ms lag).
    private func rebuildStationCloudGeometry() {
        stationsNode?.removeFromParentNode()
        stationsNode = nil
        stationsMaterial = nil

        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var texcoords: [SIMD2<Float>] = []
        var indices: [UInt32] = []

        let geoStations = stations.filter { $0.coordinate != nil }
        guard !geoStations.isEmpty else { return }

        positions.reserveCapacity(geoStations.count * 4)
        normals.reserveCapacity(geoStations.count * 4)
        texcoords.reserveCapacity(geoStations.count * 4)
        indices.reserveCapacity(geoStations.count * 6)

        let corners: [SIMD2<Float>] = [
            SIMD2<Float>(0, 0),
            SIMD2<Float>(1, 0),
            SIMD2<Float>(1, 1),
            SIMD2<Float>(0, 1)
        ]

        for station in geoStations {
            guard let coord = station.coordinate else { continue }
            let p = GlobeMath.spherePosition(latitude: coord.latitude, longitude: coord.longitude, radius: 1.0035)
            let n = simd_normalize(p)
            let base = UInt32(positions.count)
            for uv in corners {
                positions.append(p)
                normals.append(n)
                texcoords.append(uv)
            }
            indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
        }

        let posData = positions.withUnsafeBufferPointer { Data(buffer: $0) }
        let normData = normals.withUnsafeBufferPointer { Data(buffer: $0) }
        let uvData = texcoords.withUnsafeBufferPointer { Data(buffer: $0) }
        let idxData = indices.withUnsafeBufferPointer { Data(buffer: $0) }

        let posSource = SCNGeometrySource(
            data: posData,
            semantic: .vertex,
            vectorCount: positions.count,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
        let normSource = SCNGeometrySource(
            data: normData,
            semantic: .normal,
            vectorCount: normals.count,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
        let uvSource = SCNGeometrySource(
            data: uvData,
            semantic: .texcoord,
            vectorCount: texcoords.count,
            usesFloatComponents: true,
            componentsPerVector: 2,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD2<Float>>.stride
        )
        let element = SCNGeometryElement(
            data: idxData,
            primitiveType: .triangles,
            primitiveCount: indices.count / 3,
            bytesPerIndex: MemoryLayout<UInt32>.size
        )

        let geometry = SCNGeometry(sources: [posSource, normSource, uvSource], elements: [element])
        // Generous bounding sphere so SceneKit never frustum-culls expanded billboards.
        geometry.boundingBox = (SCNVector3(-1.2, -1.2, -1.2), SCNVector3(1.2, 1.2, 1.2))

        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = theme.mapSignalNS
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        material.readsFromDepthBuffer = false
        material.colorBufferWriteMask = [.red, .green, .blue]

        material.shaderModifiers = [
            .geometry: """
            uniform float pixelToWorld;
            float4x4 mv = scn_node.modelViewTransform;
            float3 camRight = normalize(float3(mv[0][0], mv[1][0], mv[2][0]));
            float3 camUp    = normalize(float3(mv[0][1], mv[1][1], mv[2][1]));
            float3 camFwd   = normalize(float3(mv[0][2], mv[1][2], mv[2][2]));
            float depth = dot(normalize(_geometry.normal), camFwd);
            if (depth < 0.0) {
                _geometry.position.xyz = float3(0.0, 0.0, -10.0);
            } else {
                float2 corner = _geometry.texcoords[0] * 2.0 - 1.0;
                float rWorld = pixelToWorld * (1.75 + depth * 1.25);
                _geometry.position.xyz += (camRight * corner.x + camUp * corner.y) * rWorld + camFwd * 0.02;
            }
            """,
            .fragment: """
            float2 uv = _surface.diffuseTexcoord * 2.0 - 1.0;
            float d = length(uv);
            if (d > 1.0) { discard_fragment(); }
            float ndotv = clamp(dot(normalize(_surface.normal), normalize(_surface.view)), 0.0, 1.0);
            float aa = 1.0 - smoothstep(0.68, 1.0, d);
            _output.color.a *= aa * (0.42 + ndotv * 0.48);
            """
        ]

        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.renderingOrder = 15
        globeRootNode.addChildNode(node)
        stationsNode = node
        stationsMaterial = material
        updateMarkerScaleUniforms()
    }

    /// Builds GPU billboarded accent rings for the selected/playing station and kinetic-landing station.
    private func rebuildSpecialMarkers() {
        selectedMarkerNode?.removeFromParentNode()
        selectedMarkerNode = nil
        selectedMarkerMaterial = nil

        highlightedMarkerNode?.removeFromParentNode()
        highlightedMarkerNode = nil
        highlightedMarkerMaterial = nil

        if let highlighted = highlightedStation,
           highlighted.uuid != selectedStation?.uuid,
           let coord = highlighted.coordinate {
            let (node, mat) = buildSingleRingMarker(
                coordinate: coord,
                accentColor: theme.accentNS,
                maxRadiusPt: 9.0,
                dotRadiusPt: 3.7,
                ringRadiusPt: 7.5,
                showOuterPulse: false,
                renderingOrder: 20
            )
            globeRootNode.addChildNode(node)
            highlightedMarkerNode = node
            highlightedMarkerMaterial = mat
        }

        if let selected = selectedStation, let coord = selected.coordinate {
            let (node, mat) = buildSingleRingMarker(
                coordinate: coord,
                accentColor: theme.accentNS,
                maxRadiusPt: isPlayingSelected ? 15.0 : 10.0,
                dotRadiusPt: 4.2,
                ringRadiusPt: 8.5,
                showOuterPulse: isPlayingSelected,
                renderingOrder: 25
            )
            globeRootNode.addChildNode(node)
            selectedMarkerNode = node
            selectedMarkerMaterial = mat
        }

        updateMarkerScaleUniforms()
    }

    private func buildSingleRingMarker(
        coordinate: GeoCoordinate,
        accentColor: NSColor,
        maxRadiusPt: Float,
        dotRadiusPt: Float,
        ringRadiusPt: Float,
        showOuterPulse: Bool,
        renderingOrder: Int
    ) -> (SCNNode, SCNMaterial) {
        let p = GlobeMath.spherePosition(latitude: coordinate.latitude, longitude: coordinate.longitude, radius: 1.005)
        let n = simd_normalize(p)
        let positions = [p, p, p, p]
        let normals = [n, n, n, n]
        let texcoords: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)]
        let indices: [UInt32] = [0, 1, 2, 0, 2, 3]

        let posSource = SCNGeometrySource(
            data: positions.withUnsafeBufferPointer { Data(buffer: $0) },
            semantic: .vertex,
            vectorCount: 4,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
        let normSource = SCNGeometrySource(
            data: normals.withUnsafeBufferPointer { Data(buffer: $0) },
            semantic: .normal,
            vectorCount: 4,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
        let uvSource = SCNGeometrySource(
            data: texcoords.withUnsafeBufferPointer { Data(buffer: $0) },
            semantic: .texcoord,
            vectorCount: 4,
            usesFloatComponents: true,
            componentsPerVector: 2,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD2<Float>>.stride
        )
        let element = SCNGeometryElement(
            data: indices.withUnsafeBufferPointer { Data(buffer: $0) },
            primitiveType: .triangles,
            primitiveCount: 2,
            bytesPerIndex: MemoryLayout<UInt32>.size
        )

        let geo = SCNGeometry(sources: [posSource, normSource, uvSource], elements: [element])
        geo.boundingBox = (SCNVector3(-1.3, -1.3, -1.3), SCNVector3(1.3, 1.3, 1.3))

        let dotNorm = dotRadiusPt / maxRadiusPt
        let ringNorm = ringRadiusPt / maxRadiusPt
        let ringHalfW = 0.72 / maxRadiusPt
        let outerRingNorm: Float = 13.5 / maxRadiusPt
        let outerHalfW = 0.55 / maxRadiusPt
        let hasOuter: Float = showOuterPulse ? 1.0 : 0.0

        let mat = SCNMaterial()
        mat.lightingModel = .constant
        mat.diffuse.contents = accentColor
        mat.isDoubleSided = true
        mat.writesToDepthBuffer = false
        mat.readsFromDepthBuffer = false
        mat.colorBufferWriteMask = [.red, .green, .blue]

        mat.shaderModifiers = [
            .geometry: """
            uniform float pixelToWorld;
            uniform float maxRadiusPt;
            float4x4 mv = scn_node.modelViewTransform;
            float3 camRight = normalize(float3(mv[0][0], mv[1][0], mv[2][0]));
            float3 camUp    = normalize(float3(mv[0][1], mv[1][1], mv[2][1]));
            float3 camFwd   = normalize(float3(mv[0][2], mv[1][2], mv[2][2]));
            float depth = dot(normalize(_geometry.normal), camFwd);
            if (depth < 0.0) {
                _geometry.position.xyz = float3(0.0, 0.0, -10.0);
            } else {
                float2 corner = _geometry.texcoords[0] * 2.0 - 1.0;
                float rWorld = pixelToWorld * maxRadiusPt;
                _geometry.position.xyz += (camRight * corner.x + camUp * corner.y) * rWorld + camFwd * 0.03;
            }
            """,
            .fragment: """
            float2 uv = _surface.diffuseTexcoord * 2.0 - 1.0;
            float d = length(uv);
            if (d > 1.0) { discard_fragment(); }
            float dotAlpha = 1.0 - smoothstep(\(dotNorm - 0.05), \(dotNorm + 0.03), d);
            float ringDist = abs(d - \(ringNorm));
            float ringAlpha = (1.0 - smoothstep(\(ringHalfW * 0.5), \(ringHalfW * 1.45), ringDist)) * 0.82;
            float outerDist = abs(d - \(outerRingNorm));
            float outerAlpha = \(hasOuter) * (1.0 - smoothstep(\(outerHalfW * 0.5), \(outerHalfW * 1.5), outerDist)) * 0.36;
            float a = clamp(max(dotAlpha, max(ringAlpha, outerAlpha)), 0.0, 1.0);
            if (a < 0.01) { discard_fragment(); }
            _output.color.a = a;
            """
        ]
        mat.setValue(NSNumber(value: maxRadiusPt), forKey: "maxRadiusPt")

        geo.materials = [mat]
        let node = SCNNode(geometry: geo)
        node.renderingOrder = renderingOrder
        return (node, mat)
    }

    private func updateMarkerScaleUniforms() {
        let w = Double(max(1, bounds.width))
        let h = Double(max(1, bounds.height))
        let radiusPx = max(1.0, GlobeMath.globeRadius(width: w, height: h, scale: globeScale))
        // 1 view point in world coordinates on the unit sphere (radius = 1.0)
        let pixelToWorld = Float(1.0 / radiusPx)
        let value = NSNumber(value: pixelToWorld)
        stationsMaterial?.setValue(value, forKey: "pixelToWorld")
        selectedMarkerMaterial?.setValue(value, forKey: "pixelToWorld")
        highlightedMarkerMaterial?.setValue(value, forKey: "pixelToWorld")
    }

    private func applyCameraAndRotation() {
        let w = Double(max(1, bounds.width))
        let h = Double(max(1, bounds.height))
        let radiusPx = GlobeMath.globeRadius(width: w, height: h, scale: globeScale)

        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        SCNTransaction.animationDuration = 0

        camera.orthographicScale = max(0.01, (h / 2.0) / max(1.0, radiusPx))

        let latRad = Float(centreLatitude * Double.pi / 180.0)
        let lonRad = Float(centreLongitude * Double.pi / 180.0)
        let qLon = simd_quatf(angle: -lonRad, axis: SIMD3<Float>(0, 1, 0))
        let qLat = simd_quatf(angle: latRad, axis: SIMD3<Float>(1, 0, 0))
        globeRootNode.simdOrientation = qLat * qLon

        updateMarkerScaleUniforms()

        SCNTransaction.commit()
        scnView.setNeedsDisplay(scnView.bounds)
    }

    private func publishStatus() {
        let targetScale = zoomAnimation?.targetScale ?? globeScale
        let status = GlobeViewportStatus(
            canZoomIn: targetScale < maximumScale - 0.001,
            canZoomOut: targetScale > minimumScale + 0.001,
            hoveredStation: hoveredStation,
            hoverPoint: hoverPoint,
            highlightedStation: highlightedStation,
            highlightPoint: highlightPoint,
            isInteracting: isDragging || kineticState.active
        )
        guard status != lastPublishedStatus else { return }
        lastPublishedStatus = status
        let handler = onStatusChanged
        DispatchQueue.main.async {
            handler?(status)
        }
    }

    // MARK: - Smooth Animations & Kinetic Physics

    private func ensureAnimationTimer() {
        guard animationTimer == nil else { return }
        lastTickTime = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stepAnimations()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    private func stopAnimationTimerIfIdle() {
        if !kineticState.active && focusAnimation == nil && zoomAnimation == nil {
            animationTimer?.invalidate()
            animationTimer = nil
        }
    }

    private func stepAnimations() {
        let now = CACurrentMediaTime()
        let dt = min(0.1, max(0.001, now - lastTickTime))
        lastTickTime = now
        var dirty = false

        if let anim = focusAnimation {
            let t = min(1.0, (now - anim.startTime) / anim.duration)
            let eased = 1.0 - pow(1.0 - t, 3.0)
            centreLatitude = GlobeMath.clamp(anim.startLat + anim.deltaLat * eased, min: -78.0, max: 78.0)
            centreLongitude = GlobeMath.wrapLongitude(anim.startLon + anim.deltaLon * eased)
            dirty = true
            if t >= 1.0 {
                focusAnimation = nil
            }
        }

        if let zAnim = zoomAnimation {
            let t = min(1.0, (now - zAnim.startTime) / zAnim.duration)
            let eased = 1.0 - pow(1.0 - t, 3.0)
            globeScale = GlobeMath.clamp(
                zAnim.startScale + (zAnim.targetScale - zAnim.startScale) * eased,
                min: minimumScale,
                max: maximumScale
            )
            dirty = true
            if t >= 1.0 {
                zoomAnimation = nil
            }
        }

        if kineticState.active {
            let next = GlobeMath.advanceKineticRotation(
                kineticState,
                elapsedSeconds: dt,
                config: KineticConfig(scale: globeScale)
            )
            kineticState = next
            centreLatitude = next.latitude
            centreLongitude = next.longitude
            dirty = true
            if !next.active {
                finishKineticRotation()
            }
        }

        if dirty {
            applyCameraAndRotation()
            updateHighlightPosition()
            publishStatus()
        }
        stopAnimationTimerIfIdle()
    }

    private func stopKineticRotation(clearLanding: Bool) {
        kineticState.active = false
        kineticState.velocityX = 0
        kineticState.velocityY = 0
        if clearLanding {
            clearLandingHighlight()
        }
        stopAnimationTimerIfIdle()
    }

    private func finishKineticRotation() {
        hoveredStation = nil
        let excluded = selectedStation?.uuid ?? ""
        highlightedStation = GlobeMath.nearestVisibleStation(
            in: stations,
            centreLatitude: centreLatitude,
            centreLongitude: centreLongitude,
            excludedUUID: excluded,
            width: Double(bounds.width),
            height: Double(bounds.height),
            scale: globeScale
        )
        updateHighlightPosition()
        rebuildSpecialMarkers()
    }

    private func animateFocus(latitude: Double, longitude: Double) {
        guard latitude.isFinite, longitude.isFinite else { return }
        stopKineticRotation(clearLanding: true)
        zoomAnimation = nil
        let targetLat = GlobeMath.clamp(latitude, min: -78.0, max: 78.0)
        let targetLon = GlobeMath.wrapLongitude(longitude)
        let deltaLat = targetLat - centreLatitude
        let deltaLon = GlobeMath.shortestLongitudeDelta(from: centreLongitude, to: targetLon)
        if abs(deltaLat) < 0.05 && abs(deltaLon) < 0.05 { return }
        focusAnimation = FocusAnimation(
            startLat: centreLatitude,
            startLon: centreLongitude,
            deltaLat: deltaLat,
            deltaLon: deltaLon,
            startTime: CACurrentMediaTime(),
            duration: 0.42
        )
        ensureAnimationTimer()
    }

    private func animateZoom(by factor: Double) {
        let base = zoomAnimation?.targetScale ?? globeScale
        animateZoom(to: base * factor)
    }

    private func animateZoom(to target: Double) {
        onInteractionStarted?()
        stopKineticRotation(clearLanding: true)
        hoveredStation = nil
        let clamped = GlobeMath.clamp(target, min: minimumScale, max: maximumScale)
        if abs(clamped - globeScale) < 0.001 { return }
        zoomAnimation = ZoomAnimation(
            startScale: globeScale,
            targetScale: clamped,
            startTime: CACurrentMediaTime(),
            duration: 0.18
        )
        ensureAnimationTimer()
        publishStatus()
    }

    private func clearLandingHighlight() {
        if highlightedStation != nil {
            highlightedStation = nil
            highlightPoint = .zero
            rebuildSpecialMarkers()
        }
    }

    private func refreshLandingHighlight() {
        guard let current = highlightedStation else { return }
        if let updated = stations.first(where: { $0.uuid == current.uuid }) {
            highlightedStation = updated
            updateHighlightPosition()
        } else {
            clearLandingHighlight()
        }
    }

    private func updateHighlightPosition() {
        guard let station = highlightedStation else { return }
        if let pos = GlobeMath.stationPosition(
            station,
            width: Double(bounds.width),
            height: Double(bounds.height),
            scale: globeScale,
            centreLatitude: centreLatitude,
            centreLongitude: centreLongitude
        ) {
            highlightPoint = CGPoint(x: pos.x, y: pos.y)
        } else {
            clearLandingHighlight()
        }
    }

    // MARK: - Hit Testing & Pointer Events

    private func stationUnderPointer(_ point: CGPoint) -> Station? {
        let w = Double(bounds.width)
        let h = Double(bounds.height)
        let radius = GlobeMath.globeRadius(width: w, height: h, scale: globeScale)
        guard radius > 0 else { return nil }

        let latRad = centreLatitude * Double.pi / 180.0
        let lonRad = centreLongitude * Double.pi / 180.0
        let sinLat = sin(latRad)
        let cosLat = cos(latRad)
        let sinLon = sin(lonRad)
        let cosLon = cos(lonRad)
        let cx = w / 2.0
        let cy = h / 2.0

        let hitSq = KineticConfig.defaultStationHitRadius * KineticConfig.defaultStationHitRadius
        let px = Double(point.x)
        let py = Double(point.y)
        var nearest: Station?
        var nearestDistSq = hitSq

        for row in hitTestStations {
            let horiz = row.worldX * cosLon + row.worldY * sinLon
            let depth = sinLat * row.worldZ + cosLat * horiz
            if depth < 0 { continue }
            let xProj = row.worldY * cosLon - row.worldX * sinLon
            let yProj = cosLat * row.worldZ - sinLat * horiz
            let sx = cx + xProj * radius
            let sy = cy - yProj * radius
            let dx = sx - px
            let dy = sy - py
            let dSq = dx * dx + dy * dy
            if dSq <= nearestDistSq {
                nearestDistSq = dSq
                nearest = row.station
            }
        }
        return nearest
    }

    private func activateAt(_ point: CGPoint) {
        clearLandingHighlight()
        if let station = stationUnderPointer(point) {
            onStationActivated?(station)
            return
        }
        let w = Double(bounds.width)
        let h = Double(bounds.height)
        let r = GlobeMath.globeRadius(width: w, height: h, scale: globeScale)
        guard r > 0 else { return }
        let nx = (Double(point.x) - w / 2.0) / r
        let ny = -(Double(point.y) - h / 2.0) / r
        guard let coord = GlobeMath.unproject(
            normalizedX: nx,
            normalizedY: ny,
            centreLatitude: centreLatitude,
            centreLongitude: centreLongitude
        ) else { return }
        if let country = GlobeMath.countryAt(features: countries, latitude: coord.latitude, longitude: coord.longitude),
           !country.code.isEmpty, country.code != "-99" {
            onCountryActivated?(country.code, country.name)
        }
    }

    public override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt
        if isDragging || kineticState.active {
            hoveredStation = nil
        } else {
            hoveredStation = stationUnderPointer(pt)
        }
        updateCursor()
        publishStatus()
    }

    public override func mouseExited(with event: NSEvent) {
        hoveredStation = nil
        NSCursor.arrow.set()
        publishStatus()
    }

    public override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        onInteractionStarted?()
        let caughtKinetic = kineticState.active
        stopKineticRotation(clearLanding: true)
        focusAnimation = nil
        zoomAnimation = nil

        suppressNextClick = caughtKinetic
        isDragging = true
        dragMoved = false
        hoveredStation = nil
        lastDragPoint = pt
        lastDragTime = CACurrentMediaTime()
        sampledVelocityX = 0
        sampledVelocityY = 0
        lastVelocityTime = 0
        updateCursor()
        publishStatus()
    }

    public override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let dx = Double(pt.x - lastDragPoint.x)
        let dy = Double(pt.y - lastDragPoint.y)
        if hypot(dx, dy) > 1.5 {
            dragMoved = true
        }
        let now = CACurrentMediaTime()
        let elapsed = now - lastDragTime
        if elapsed > 0.001 && elapsed <= 0.25 {
            let vx = dx / elapsed
            let vy = dy / elapsed
            if lastVelocityTime > 0 {
                sampledVelocityX = sampledVelocityX * 0.25 + vx * 0.75
                sampledVelocityY = sampledVelocityY * 0.25 + vy * 0.75
            } else {
                sampledVelocityX = vx
                sampledVelocityY = vy
            }
            lastVelocityTime = now
        }
        lastDragPoint = pt
        lastDragTime = now

        centreLongitude = GlobeMath.wrapLongitude(
            centreLongitude - dx * KineticConfig.defaultLongitudeSensitivity / globeScale
        )
        centreLatitude = GlobeMath.clamp(
            centreLatitude + dy * KineticConfig.defaultLatitudeSensitivity / globeScale,
            min: -78.0,
            max: 78.0
        )
        applyCameraAndRotation()
    }

    public override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        let pt = convert(event.locationInWindow, from: nil)
        isDragging = false

        if !dragMoved {
            if suppressNextClick {
                suppressNextClick = false
            } else {
                activateAt(pt)
            }
            hoveredStation = stationUnderPointer(pt)
            updateCursor()
            publishStatus()
            return
        }

        let sampleAge = lastVelocityTime > 0 ? (CACurrentMediaTime() - lastVelocityTime) : .infinity
        if sampleAge <= 0.1 {
            let launch = GlobeMath.kineticLaunchVelocity(
                x: sampledVelocityX,
                y: sampledVelocityY
            )
            if launch.active {
                kineticState = KineticRotationState(
                    longitude: centreLongitude,
                    latitude: centreLatitude,
                    velocityX: launch.x,
                    velocityY: launch.y,
                    active: true
                )
                ensureAnimationTimer()
            }
        }
        updateCursor()
        publishStatus()
    }

    public override func scrollWheel(with event: NSEvent) {
        onInteractionStarted?()
        stopKineticRotation(clearLanding: true)
        focusAnimation = nil
        zoomAnimation = nil
        hoveredStation = nil

        let deltaY = Double(event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 12.0)
        let factor = exp(deltaY / 280.0)
        globeScale = GlobeMath.clamp(globeScale * factor, min: minimumScale, max: maximumScale)
        applyCameraAndRotation()
        updateHighlightPosition()
        publishStatus()
    }

    @objc private func handleMagnify(_ gesture: NSMagnificationGestureRecognizer) {
        onInteractionStarted?()
        stopKineticRotation(clearLanding: true)
        focusAnimation = nil
        zoomAnimation = nil
        hoveredStation = nil

        let factor = 1.0 + Double(gesture.magnification)
        gesture.magnification = 0
        globeScale = GlobeMath.clamp(globeScale * max(0.5, factor), min: minimumScale, max: maximumScale)
        applyCameraAndRotation()
        updateHighlightPosition()
        publishStatus()
    }

    private func updateCursor() {
        if isDragging {
            NSCursor.closedHand.set()
        } else if hoveredStation != nil {
            NSCursor.pointingHand.set()
        } else {
            NSCursor.openHand.set()
        }
    }

    private static func prepareHitTestStations(_ stations: [Station]) -> [HitTestStation] {
        var output: [HitTestStation] = []
        output.reserveCapacity(stations.count)
        let degToRad = Double.pi / 180.0
        for station in stations {
            guard let coord = station.coordinate else { continue }
            let lat = coord.latitude * degToRad
            let lon = coord.longitude * degToRad
            let cosLat = cos(lat)
            output.append(HitTestStation(
                station: station,
                worldX: cosLat * cos(lon),
                worldY: cosLat * sin(lon),
                worldZ: sin(lat)
            ))
        }
        return output
    }
}
