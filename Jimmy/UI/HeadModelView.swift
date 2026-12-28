import SceneKit
import SwiftUI

public enum AvatarGuideMode: Equatable, Sendable {
    case holdStill
    case guideNod
    case guideShake
    case liveTracking
}

/// Native SceneKit stylized 3D Coach Avatar (`coach.scn`, Mixamo-rigged character).
/// Drives `mixamorig:Head` directly from AirPods pitch/roll/yaw (in radians) or plays guided nod/shake demos.
public struct HeadModelView: UIViewRepresentable {
    public var pitch: Double
    public var roll: Double
    public var yaw: Double
    public var guideMode: AvatarGuideMode

    public init(
        pitch: Double = 0,
        roll: Double = 0,
        yaw: Double = 0,
        guideMode: AvatarGuideMode = .liveTracking
    ) {
        self.pitch = pitch
        self.roll = roll
        self.yaw = yaw
        self.guideMode = guideMode
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = false
        view.autoenablesDefaultLighting = false
        view.rendersContinuously = false

        let scene = SCNScene()
        view.scene = scene

        // Warm, flattering studio portrait lighting
        let keyLight = SCNNode()
        keyLight.light = SCNLight()
        keyLight.light?.type = .directional
        keyLight.light?.intensity = 950
        keyLight.light?.color = UIColor(red: 1.0, green: 0.98, blue: 0.95, alpha: 1.0)
        keyLight.eulerAngles = SCNVector3(-0.45, 0.38, 0)
        scene.rootNode.addChildNode(keyLight)

        let fillLight = SCNNode()
        fillLight.light = SCNLight()
        fillLight.light?.type = .directional
        fillLight.light?.intensity = 420
        fillLight.light?.color = UIColor(red: 0.85, green: 0.92, blue: 1.0, alpha: 1.0)
        fillLight.eulerAngles = SCNVector3(-0.15, -0.65, 0)
        scene.rootNode.addChildNode(fillLight)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 380
        ambient.light?.color = UIColor(white: 0.96, alpha: 1.0)
        scene.rootNode.addChildNode(ambient)

        let avatarContainer = SCNNode()
        scene.rootNode.addChildNode(avatarContainer)

        var cameraTarget = SCNVector3(0, 1.48, 0)
        var cameraPos = SCNVector3(0.22, 1.56, 0.92)

        if let modelURL = Bundle.main.url(forResource: "coach", withExtension: "scn"),
           let loadedScene = try? SCNScene(url: modelURL, options: nil) {
            for child in loadedScene.rootNode.childNodes {
                avatarContainer.addChildNode(child)
            }

            func findBone(_ suffix: String) -> SCNNode? {
                var found: SCNNode?
                avatarContainer.enumerateChildNodes { node, stop in
                    if let name = node.name, name.hasSuffix(suffix) {
                        found = node
                        stop.pointee = true
                    }
                }
                return found
            }

            let headNode = findBone("Head")
            let leftArm = findBone("LeftArm")
            let leftForeArm = findBone("LeftForeArm")
            let rightArm = findBone("RightArm")
            let rightForeArm = findBone("RightForeArm")

            // Relax both arms symmetrically down from T-pose (Mixamo shoulder local Y runs along the arm)
            leftArm?.simdLocalRotate(by: simd_quatf(angle: 1.12, axis: SIMD3<Float>(1, 0, 0)))
            leftForeArm?.simdLocalRotate(by: simd_quatf(angle: 0.18, axis: SIMD3<Float>(1, 0, 0)))
            rightArm?.simdLocalRotate(by: simd_quatf(angle: 1.12, axis: SIMD3<Float>(1, 0, 0)))
            rightForeArm?.simdLocalRotate(by: simd_quatf(angle: 0.18, axis: SIMD3<Float>(1, 0, 0)))

            if let headNode {
                context.coordinator.headNode = headNode
                context.coordinator.baseHeadEuler = headNode.eulerAngles

                let hp = headNode.worldPosition
                let unitScale: Float = hp.y > 10 ? 100.0 : 1.0

                // Clean portrait framing with comfortable headroom around hair & headphones
                cameraTarget = SCNVector3(hp.x, hp.y - 0.04 * unitScale, hp.z)
                cameraPos = SCNVector3(hp.x + 0.16 * unitScale, hp.y + 0.04 * unitScale, hp.z + 1.08 * unitScale)
            }
        }

        let cameraNode = SCNNode()
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.fieldOfView = 34
        cameraNode.camera?.zNear = 0.05
        cameraNode.camera?.zFar = 1000
        cameraNode.position = cameraPos
        cameraNode.look(at: cameraTarget)
        scene.rootNode.addChildNode(cameraNode)

        context.coordinator.apply(pitch: pitch, roll: roll, yaw: yaw, guideMode: guideMode)
        return view
    }

    public func updateUIView(_ uiView: SCNView, context: Context) {
        context.coordinator.apply(pitch: pitch, roll: roll, yaw: yaw, guideMode: guideMode)
    }

    public final class Coordinator {
        var headNode: SCNNode?
        var baseHeadEuler: SCNVector3 = SCNVector3Zero
        private var activeGuideMode: AvatarGuideMode?

        func apply(pitch: Double, roll: Double, yaw: Double, guideMode: AvatarGuideMode) {
            guard let head = headNode else { return }

            if activeGuideMode != guideMode {
                head.removeAction(forKey: "guide")
                activeGuideMode = guideMode

                let bx = CGFloat(baseHeadEuler.x)
                let by = CGFloat(baseHeadEuler.y)
                let bz = CGFloat(baseHeadEuler.z)

                switch guideMode {
                case .guideNod:
                    let down = SCNAction.rotateTo(x: bx + 0.42, y: by, z: bz, duration: 0.30)
                    down.timingMode = .easeInEaseOut
                    let up = SCNAction.rotateTo(x: bx - 0.10, y: by, z: bz, duration: 0.30)
                    up.timingMode = .easeInEaseOut
                    let rest = SCNAction.rotateTo(x: bx, y: by, z: bz, duration: 0.24)
                    let pause = SCNAction.wait(duration: 0.55)
                    head.runAction(.repeatForever(.sequence([down, up, rest, pause])), forKey: "guide")
                case .guideShake:
                    let left = SCNAction.rotateTo(x: bx, y: by + 0.48, z: bz, duration: 0.28)
                    left.timingMode = .easeInEaseOut
                    let right = SCNAction.rotateTo(x: bx, y: by - 0.48, z: bz, duration: 0.34)
                    right.timingMode = .easeInEaseOut
                    let center = SCNAction.rotateTo(x: bx, y: by, z: bz, duration: 0.24)
                    let pause = SCNAction.wait(duration: 0.55)
                    head.runAction(.repeatForever(.sequence([left, right, center, pause])), forKey: "guide")
                case .holdStill, .liveTracking:
                    break
                }
            }

            if guideMode == .holdStill || guideMode == .liveTracking {
                let targetX = baseHeadEuler.x + Float(-pitch)
                let targetY = baseHeadEuler.y + Float(yaw)
                let targetZ = baseHeadEuler.z + Float(-roll)
                SCNTransaction.begin()
                SCNTransaction.animationDuration = 0.06
                head.eulerAngles = SCNVector3(targetX, targetY, targetZ)
                SCNTransaction.commit()
            }
        }
    }
}
