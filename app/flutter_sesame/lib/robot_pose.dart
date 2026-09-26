/// Joint names in firmware channel order (PCA9685 CH0-CH7).
const robotJoints = ['R1', 'R2', 'L1', 'L2', 'R4', 'R3', 'L3', 'L4'];

/// Mirrors firmware `MotionController::Stand()`; also the pose of the 3D
/// model as exported.
const standPose = {
  'R1': 135, 'R2': 45, 'L1': 45, 'L2': 135, //
  'R4': 0, 'R3': 180, 'L3': 0, 'L4': 180,
};

/// Mirrors firmware `MotionController::Rest()`.
const restPose = {
  'R1': 90, 'R2': 90, 'L1': 90, 'L2': 90, //
  'R4': 90, 'R3': 90, 'L3': 90, 'L4': 90,
};
