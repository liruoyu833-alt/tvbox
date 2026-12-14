import SwiftUI
import SceneKit
import UIKit

/// 3D 车模视图：优先加载 bundle 内的 car03.obj（若有），否则用程序化建模的
/// 03 风格轿跑模型。拖动旋转，静置时缓慢自转。
struct Car3DView: UIViewRepresentable {
    @Binding var angle: Double

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = false
        view.autoenablesDefaultLighting = false
        let scene = CarSceneBuilder.build()
        view.scene = scene
        context.coordinator.carNode = scene.rootNode.childNode(withName: "car", recursively: false)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.carNode?.eulerAngles.y = Float(angle)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var carNode: SCNNode?
    }
}

enum CarSceneBuilder {
    static func build() -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = UIColor.clear
        scene.lightingEnvironment.contents = environmentImage()
        scene.lightingEnvironment.intensity = 1.1

        let car = SCNNode()
        car.name = "car"
        if let objNode = loadOBJModel() {
            car.addChildNode(objNode)
        } else {
            buildProceduralCar(into: car)
        }
        scene.rootNode.addChildNode(car)

        // 地面：深色反光地板
        let floor = SCNFloor()
        floor.reflectivity = 0.22
        floor.reflectionFalloffEnd = 6
        let floorMat = SCNMaterial()
        floorMat.lightingModel = .physicallyBased
        floorMat.diffuse.contents = UIColor(white: 0.04, alpha: 1)
        floorMat.roughness.contents = 0.4
        floorMat.metalness.contents = 0.6
        floor.materials = [floorMat]
        let floorNode = SCNNode(geometry: floor)
        floorNode.position.y = 0.001
        scene.rootNode.addChildNode(floorNode)

        // 灯光：主光 + 橙/青轮廓光 + 环境光
        let key = SCNLight()
        key.type = .directional
        key.intensity = 900
        key.castsShadow = true
        key.shadowRadius = 8
        key.shadowColor = UIColor(white: 0, alpha: 0.55)
        let keyNode = SCNNode()
        keyNode.light = key
        keyNode.position = SCNVector3(4, 7, 3)
        keyNode.look(at: SCNVector3(0, 0.5, 0))
        scene.rootNode.addChildNode(keyNode)

        addPointLight(scene, color: UIColor(red: 1, green: 0.42, blue: 0, alpha: 1),
                      position: SCNVector3(-6, 2.2, -4), intensity: 260)
        addPointLight(scene, color: UIColor(red: 0.1, green: 0.75, blue: 0.9, alpha: 1),
                      position: SCNVector3(5, 1.6, -5), intensity: 200)

        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 260
        ambient.color = UIColor(white: 0.75, alpha: 1)
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        // 相机
        let camera = SCNCamera()
        camera.fieldOfView = 38
        camera.zNear = 0.1
        camera.zFar = 60
        let cameraNode = SCNNode()
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(5.4, 2.1, 5.4)
        cameraNode.look(at: SCNVector3(0, 0.55, 0))
        scene.rootNode.addChildNode(cameraNode)

        return scene
    }

    private static func addPointLight(_ scene: SCNScene, color: UIColor,
                                      position: SCNVector3, intensity: CGFloat) {
        let light = SCNLight()
        light.type = .omni
        light.color = color
        light.intensity = intensity
        light.attenuationStartDistance = 4
        light.attenuationEndDistance = 22
        let node = SCNNode()
        node.light = light
        node.position = position
        scene.rootNode.addChildNode(node)
    }

    /// 生成一张深色影棚环境贴图，给车漆提供反射。
    private static func environmentImage() -> UIImage {
        let size = CGSize(width: 1024, height: 512)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let colors = [
                UIColor(white: 0.02, alpha: 1).cgColor,
                UIColor(white: 0.16, alpha: 1).cgColor,
                UIColor(white: 0.55, alpha: 1).cgColor,
                UIColor(white: 0.10, alpha: 1).cgColor,
                UIColor(white: 0.01, alpha: 1).cgColor
            ] as CFArray
            let locations: [CGFloat] = [0, 0.38, 0.5, 0.62, 1]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors, locations: locations) {
                cg.drawLinearGradient(gradient, start: .zero,
                                      end: CGPoint(x: 0, y: size.height), options: [])
            }
            // 顶部柔光箱
            cg.setFillColor(UIColor(white: 1, alpha: 0.85).cgColor)
            cg.fillEllipse(in: CGRect(x: 300, y: 60, width: 420, height: 90))
            // 橙色氛围光斑
            cg.setFillColor(UIColor(red: 1, green: 0.42, blue: 0, alpha: 0.55).cgColor)
            cg.fillEllipse(in: CGRect(x: 60, y: 210, width: 200, height: 120))
            cg.setFillColor(UIColor(red: 0.1, green: 0.75, blue: 0.9, alpha: 0.45).cgColor)
            cg.fillEllipse(in: CGRect(x: 780, y: 210, width: 200, height: 120))
        }
    }

    // MARK: - OBJ 模型（可选素材）

    private static func loadOBJModel() -> SCNNode? {
        guard let url = Bundle.main.url(forResource: "car03", withExtension: "obj"),
              let modelScene = try? SCNScene(url: url, options: nil) else {
            return nil
        }
        let wrapper = SCNNode()
        for child in modelScene.rootNode.childNodes {
            wrapper.addChildNode(child.clone())
        }
        let (minB, maxB) = wrapper.boundingBox
        let sizeX = maxB.x - minB.x
        let sizeY = maxB.y - minB.y
        let sizeZ = maxB.z - minB.z
        let length = max(sizeX, sizeZ)
        guard length > 0.01, sizeY > 0.01 else { return nil }
        let scale = 4.68 / length
        wrapper.scale = SCNVector3(scale, scale, scale)
        // 居中并落地；若模型长边在 Z 轴，旋转 90° 让车头朝 +X
        if sizeZ > sizeX {
            wrapper.eulerAngles.y = .pi / 2
        }
        let centerX = (minB.x + maxB.x) / 2 * scale
        let centerZ = (minB.z + maxB.z) / 2 * scale
        if sizeZ > sizeX {
            wrapper.position = SCNVector3(-centerZ, -minB.y * scale, centerX)
        } else {
            wrapper.position = SCNVector3(-centerX, -minB.y * scale, -centerZ)
        }
        let paint = paintMaterial()
        wrapper.enumerateChildNodes { node, _ in
            node.geometry?.materials = [paint]
            node.castsShadow = true
        }
        return wrapper
    }

    // MARK: - 程序化车模（03 风格轿跑）

    private static func paintMaterial() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(red: 0.16, green: 0.17, blue: 0.19, alpha: 1)
        m.metalness.contents = 0.85
        m.roughness.contents = 0.32
        m.clearCoat.contents = 1.0
        m.clearCoatRoughness.contents = 0.08
        return m
    }

    private static func glassMaterial() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(red: 0.03, green: 0.05, blue: 0.08, alpha: 1)
        m.metalness.contents = 0.9
        m.roughness.contents = 0.08
        return m
    }

    private static func matteBlack() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(white: 0.03, alpha: 1)
        m.metalness.contents = 0.2
        m.roughness.contents = 0.85
        return m
    }

    private static func emissive(_ color: UIColor, intensity: CGFloat = 1.6) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color
        m.emission.contents = color
        m.emission.intensity = intensity
        return m
    }

    /// 用侧面轮廓拉伸出车身/座舱。points 为 (x=车长方向, y=高度)。
    private static func extrudedProfile(points: [(CGFloat, CGFloat)], width: CGFloat,
                                        material: SCNMaterial, bevel: CGFloat = 0.06) -> SCNNode {
        let path = UIBezierPath()
        guard let first = points.first else { return SCNNode() }
        path.move(to: CGPoint(x: first.0, y: first.1))
        for p in points.dropFirst() {
            path.addLine(to: CGPoint(x: p.0, y: p.1))
        }
        path.close()
        let shape = SCNShape(path: path, extrusionDepth: width)
        shape.chamferRadius = bevel
        shape.chamferMode = .both
        shape.materials = [material]
        let node = SCNNode(geometry: shape)
        node.position.z = Float(-width / 2)
        node.castsShadow = true
        return node
    }

    private static func box(_ size: SCNVector3, _ position: SCNVector3,
                            _ material: SCNMaterial, radius: CGFloat = 0.02,
                            euler: SCNVector3 = SCNVector3Zero) -> SCNNode {
        let geo = SCNBox(width: CGFloat(size.x), height: CGFloat(size.y),
                         length: CGFloat(size.z), chamferRadius: radius)
        geo.materials = [material]
        let node = SCNNode(geometry: geo)
        node.position = position
        node.eulerAngles = euler
        node.castsShadow = true
        return node
    }

    private static func buildProceduralCar(into car: SCNNode) {
        let paint = paintMaterial()
        let glass = glassMaterial()
        let black = matteBlack()

        // 下车身轮廓（车头 +X）
        let bodyProfile: [(CGFloat, CGFloat)] = [
            (2.28, 0.30), (2.36, 0.52), (2.32, 0.74), (2.05, 0.86),
            (1.45, 0.94), (0.95, 0.99), (-0.60, 1.03), (-1.85, 1.06),
            (-2.28, 0.98), (-2.36, 0.72), (-2.32, 0.42), (-2.18, 0.28),
            (2.10, 0.24)
        ]
        car.addChildNode(extrudedProfile(points: bodyProfile, width: 1.72,
                                         material: paint, bevel: 0.09))

        // 座舱玻璃
        let cabinProfile: [(CGFloat, CGFloat)] = [
            (0.98, 0.96), (0.38, 1.38), (-0.05, 1.45), (-0.85, 1.44),
            (-1.72, 1.05), (-1.55, 0.98), (0.80, 0.94)
        ]
        car.addChildNode(extrudedProfile(points: cabinProfile, width: 1.50,
                                         material: glass, bevel: 0.10))

        // 车顶（车身色薄层）
        let roofProfile: [(CGFloat, CGFloat)] = [
            (0.42, 1.40), (-0.05, 1.475), (-0.88, 1.465), (-0.80, 1.40), (0.30, 1.385)
        ]
        car.addChildNode(extrudedProfile(points: roofProfile, width: 1.34,
                                         material: paint, bevel: 0.03))

        // 前格栅 + 下包围
        car.addChildNode(box(SCNVector3(0.10, 0.30, 1.34), SCNVector3(2.30, 0.55, 0), black, radius: 0.04))
        car.addChildNode(box(SCNVector3(0.12, 0.16, 1.60), SCNVector3(2.26, 0.30, 0), black, radius: 0.04))
        // 后包围 + 尾翼
        car.addChildNode(box(SCNVector3(0.12, 0.22, 1.58), SCNVector3(-2.30, 0.36, 0), black, radius: 0.04))
        car.addChildNode(box(SCNVector3(0.34, 0.045, 1.30), SCNVector3(-2.22, 1.10, 0), black,
                             radius: 0.02, euler: SCNVector3(0, 0, 0.10)))
        // 侧裙
        for side: Float in [-1, 1] {
            car.addChildNode(box(SCNVector3(2.5, 0.14, 0.08),
                                 SCNVector3(0, 0.26, side * 0.86), black, radius: 0.03))
            // 后视镜
            car.addChildNode(box(SCNVector3(0.22, 0.10, 0.12),
                                 SCNVector3(0.78, 1.06, side * 0.92), paint, radius: 0.04))
        }

        // 灯组：分体式日行灯 + 主大灯 + 贯穿尾灯
        let drl = emissive(UIColor(white: 1, alpha: 1), intensity: 2.2)
        let tail = emissive(UIColor(red: 1, green: 0.08, blue: 0.12, alpha: 1), intensity: 2.0)
        for side: Float in [-1, 1] {
            car.addChildNode(box(SCNVector3(0.06, 0.05, 0.52),
                                 SCNVector3(2.33, 0.86, side * 0.52), drl, radius: 0.02,
                                 euler: SCNVector3(0, side * -0.18, 0)))
            car.addChildNode(box(SCNVector3(0.06, 0.13, 0.44),
                                 SCNVector3(2.34, 0.64, side * 0.56), drl, radius: 0.03,
                                 euler: SCNVector3(0, side * -0.15, 0)))
        }
        car.addChildNode(box(SCNVector3(0.06, 0.07, 1.52), SCNVector3(-2.35, 0.90, 0), tail, radius: 0.03))

        // 车轮
        for x: Float in [1.37, -1.37] {
            for side: Float in [-1, 1] {
                car.addChildNode(wheel(position: SCNVector3(x, 0.35, side * 0.80), side: side))
                // 轮拱暗影
                let arch = SCNCylinder(radius: 0.44, height: 0.04)
                arch.materials = [black]
                let archNode = SCNNode(geometry: arch)
                archNode.position = SCNVector3(x, 0.38, side * 0.855)
                archNode.eulerAngles.x = .pi / 2
                car.addChildNode(archNode)
            }
        }
    }

    private static func wheel(position: SCNVector3, side: Float) -> SCNNode {
        let wheel = SCNNode()
        wheel.position = position

        let tire = SCNTorus(ringRadius: 0.255, pipeRadius: 0.105)
        tire.materials = [matteBlack()]
        let tireNode = SCNNode(geometry: tire)
        tireNode.castsShadow = true
        wheel.addChildNode(tireNode)

        let rimMat = SCNMaterial()
        rimMat.lightingModel = .physicallyBased
        rimMat.diffuse.contents = UIColor(white: 0.55, alpha: 1)
        rimMat.metalness.contents = 1.0
        rimMat.roughness.contents = 0.25

        let hub = SCNCylinder(radius: 0.07, height: 0.16)
        hub.materials = [rimMat]
        let hubNode = SCNNode(geometry: hub)
        hubNode.eulerAngles.x = .pi / 2
        wheel.addChildNode(hubNode)

        for i in 0..<5 {
            let spoke = SCNBox(width: 0.055, height: 0.46, length: 0.07, chamferRadius: 0.015)
            spoke.materials = [rimMat]
            let spokeNode = SCNNode(geometry: spoke)
            spokeNode.eulerAngles.z = Float(i) * .pi * 2 / 5
            spokeNode.position.z = side * 0.045
            wheel.addChildNode(spokeNode)
        }
        return wheel
    }
}
