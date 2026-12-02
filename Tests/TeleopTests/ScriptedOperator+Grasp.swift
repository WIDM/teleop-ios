import simd
import TeleopCore
import XCTest
@testable import Teleop

extension ScriptedOperator {
    /// A miss and a grasp with the scheme's own inputs: open, close 4 cm behind the object (toward the robot's base,
    /// so the open jaws, which stand left and right of it, close on nothing), lift, open, go to the grasp point, close
    /// on the object, lift. False, after failing the test, when a step could not be done.
    @discardableResult
    func missThenGrasp() -> Bool {
        guard let object = model.link.objectPosition else {
            XCTFail("\(mode): the server reported no task object")
            return false
        }
        let up = SIMD3<Float>(frames.upVector)
        let lift = up * 0.03
        let behind =
            SIMD3<Float>(frames.base(fromOperator: SIMD3(0, -0.04, 0)) - frames.base(fromOperator: .zero))
        let grasp = profile.inBase(world: object) - profile.toolOffset
        gripper(.open, seconds: 5)
        guard moveArm(to: grasp + behind + lift, "above the spot behind the object"),
            moveArm(to: grasp + behind, "behind the object", maxHolds: 3)
        else {
            XCTFail("\(mode): the arm could not reach the spot behind the object")
            return false
        }
        gripper(.closed, seconds: 4)
        moveArm(to: grasp + behind + lift, "lift with nothing in the jaws", maxHolds: 2)
        pump(1.0)
        gripper(.open, seconds: 5)
        guard moveArm(to: grasp + lift, "above the grasp point"), moveArm(to: grasp, "grasp point", maxHolds: 3) else {
            XCTFail("\(mode): the arm could not reach the grasp point")
            return false
        }
        gripper(.closed, seconds: 15)
        moveArm(to: grasp + lift, "lift 3 cm", maxHolds: 2)
        pump(1.0)
        return true
    }
}
