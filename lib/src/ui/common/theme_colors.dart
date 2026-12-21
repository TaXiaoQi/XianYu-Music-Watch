import 'package:flutter/material.dart';

// 腕上端统一设计色板。页面/组件不得再散落 `Color(0x...)` 字面量；需要新增
// 语义色时先在此登记，保证圆屏、方屏和深浅底色的可读性调整只改一处。

/// 品牌主色（强调粉红）：主按钮、选中态、进度高亮统一取色。
const Color kAccent = Color(0xFFFF4D6E);

/// 浅强调色：次级强调文字/图标、未选中高亮态。
const Color kAccentSoft = Color(0xFFFF8FA3);

/// 错误/危险提示色（偏亮粉红，暗底可读）。
const Color kDanger = Color(0xFFFF6B81);

/// 强烈危险色：删除、停止等破坏性操作。
const Color kDangerStrong = Color(0xFFEC4141);

/// 功能图标蓝色。
const Color kBlue = Color(0xFF4A90D9);

/// 功能图标绿色（柔和）。
const Color kGreen = Color(0xFF5FA97C);

/// 成功/在线状态绿色。
const Color kSuccess = Color(0xFF34C759);

/// 成功状态浅绿色（暗底文字/图标）。
const Color kSuccessSoft = Color(0xFF7EE38B);

/// 青绿色强调色。
const Color kTealGreen = Color(0xFF3DB98A);

/// 深色页面底色。
const Color kBackgroundDeep = Color(0xFF101014);

/// 更深的遮罩/全屏背景底色。
const Color kBackgroundDark = Color(0xFF0C0C0F);

/// 标准卡片/输入框表面色。
const Color kSurface = Color(0xFF1A1A1E);

/// 抬升表面色（弹窗/输入区域）。
const Color kSurfaceElevated = Color(0xFF232326);

/// 标准列表瓦片底色（功能页胶囊条目）。
const Color kSteppedTileBg = Color(0xFF1E1E22);

/// 描边/分隔线灰色。
const Color kBorderGrey = Color(0xFF3A3A42);

/// 纯白（用于明确需要纯白的图标/文字，普通文字优先 white70）。
const Color kPureWhite = Color(0xFFFFFFFF);

/// 琥珀色强调。
const Color kAmber = Color(0xFFE8A33D);

/// 金色强调。
const Color kGold = Color(0xFFE8A84C);

/// 柔和靛蓝。
const Color kIndigoSoft = Color(0xFF8E8EF0);

/// 珊瑚橙。
const Color kCoral = Color(0xFFE8694D);

/// 洋红。
const Color kMagenta = Color(0xFFD94A8C);

/// 紫色强调。
const Color kPurple = Color(0xFFA855F7);

/// 警告橙色。
const Color kWarning = Color(0xFFE6A23C);

/// 高亮蓝。
const Color kBlueBright = Color(0xFF3D7BFD);

/// 青色。
const Color kCyan = Color(0xFF4DA3B8);

/// 紫罗兰。
const Color kViolet = Color(0xFF9B6BD9);

/// 薄荷绿。
const Color kMint = Color(0xFF52B788);

/// 天蓝。
const Color kSkyBlue = Color(0xFF5B8DEF);

/// 橙色。
const Color kOrange = Color(0xFFE8963D);

/// 深青。
const Color kTeal = Color(0xFF4CA6A6);

/// 蓝紫。
const Color kBlueIndigo = Color(0xFF6B7DE8);

/// 薰衣草紫。
const Color kLavender = Color(0xFFB07EE8);
