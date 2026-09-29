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

/// Chinese labels for motion commands and faces shared by the pages.
String robotLabel(String name) =>
    const {
      'forward': '前进',
      'backward': '后退',
      'left': '左转',
      'right': '右转',
      'wave': '挥手',
      'dance': '跳舞',
      'swim': '游泳',
      'point': '指向',
      'pushup': '俯卧撑',
      'bow': '鞠躬',
      'cute': '卖萌',
      'shake': '摇摆',
      'shrug': '耸肩',
      'crab': '横走',
      'worm': '蠕动',
      'freaky': '怪诞',
      'dead': '躺倒',
      'stand': '站立',
      'walk': '走路',
      'rest': '休息',
      'idle': '待机',
      'happy': '开心',
      'love': '喜爱',
      'excited': '兴奋',
      'surprised': '惊讶',
      'confused': '困惑',
      'thinking': '思考',
      'brainstorm': '思考中',
      'sad': '难过',
      'angry': '生气',
      'sleepy': '困倦',
    }[name] ??
    name;
