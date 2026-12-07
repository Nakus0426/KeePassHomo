import { curves } from '@kit.ArkUI'

// 全局动效契约，时长分级对齐 HarmonyOS《动效属性》：
// 瞬时 0ms、纯颜色 100ms、小范围 150ms、局部结构 200ms、复杂形变 300ms、全屏转场 350ms、解锁分屏 500ms。
// 弹簧曲线只作用于位移、缩放和尺寸；颜色变化始终用贝塞尔，避免过冲造成色相抖动。
export class AnimationTokens {
  static readonly DURATION_INSTANT: number = 0
  static readonly DURATION_COLOR: number = 100
  static readonly DURATION_SMALL: number = 150
  static readonly DURATION_LOCAL: number = 200
  static readonly DURATION_ROUTE: number = 350
  static readonly DURATION_COMPLEX: number = 300
  static readonly DURATION_STRUCTURAL: number = 500
  // 瞬态加载至少保留时长，避免一闪而过。
  static readonly DURATION_MIN_VISIBLE: number = 300
  static readonly DURATION_LOADING_BEAT: number = 455
  static readonly DURATION_LOADING_FADE: number = 240
  static readonly DURATION_LOADING_DELAY: number = 400

  static readonly EASE_STATE: ICurve = curves.cubicBezierCurve(0.2, 0, 0, 1)
  static readonly EASE_ENTER: ICurve = curves.cubicBezierCurve(0, 0, 0, 1)
  static readonly EASE_EXIT: ICurve = curves.cubicBezierCurve(0.3, 0, 0.8, 0.15)

  // 弹簧自动计算时长，不传 duration。
  static readonly SPRING_PRESS_RELEASE: ICurve = curves.springMotion(0.35, 0.9, 0)
  static readonly SPRING_LAYER: ICurve = curves.springMotion(0.55, 0.85, 0)
  static readonly SPRING_LIST: ICurve = curves.springMotion(0.45, 0.9, 0)

  // 颜色与透明度反馈的常态过渡，也用于松开后的回落。
  static readonly COLOR_ANIMATION: AnimateParam = {
    duration: AnimationTokens.DURATION_COLOR,
    curve: AnimationTokens.EASE_STATE,
  }
  // 按下立即到位，轻触也能看到完整反馈。
  static readonly PRESS_IN_ANIMATION: AnimateParam = {
    duration: AnimationTokens.DURATION_INSTANT,
    curve: AnimationTokens.EASE_STATE,
  }
  // 几何按压：按下立即到位，松开由弹簧回位。
  static readonly PRESS_RELEASE_ANIMATION: AnimateParam = {
    curve: AnimationTokens.SPRING_PRESS_RELEASE,
  }
  // 面板与层级切换的位移。
  static readonly LAYER_ANIMATION: AnimateParam = {
    curve: AnimationTokens.SPRING_LAYER,
  }
  // 列表增删的位移。
  static readonly LIST_ANIMATION: AnimateParam = {
    curve: AnimationTokens.SPRING_LIST,
  }
  // 离场：列表行塌陷、提示条撤出。动画结束即提交删除，时长必须确定，不能交给弹簧自动计算。
  static readonly EXIT_ANIMATION: AnimateParam = {
    duration: AnimationTokens.DURATION_LOCAL,
    curve: AnimationTokens.EASE_EXIT,
  }
  // 小范围位移与尺寸变化：开关、勾选、清除按钮。
  static readonly SMALL_ANIMATION: AnimateParam = {
    duration: AnimationTokens.DURATION_SMALL,
    curve: AnimationTokens.EASE_STATE,
  }
  // 局部结构变化：页签栏显隐、提示条进出。
  static readonly LOCAL_ANIMATION: AnimateParam = {
    duration: AnimationTokens.DURATION_LOCAL,
    curve: AnimationTokens.EASE_ENTER,
  }
  // 同位置换内容：筛选结果、列表刷新、卡号显隐。
  static readonly CONTENT_ANIMATION: AnimateParam = {
    duration: AnimationTokens.DURATION_LOCAL,
    curve: AnimationTokens.EASE_STATE,
  }

  // 按压反馈：按下立即到位，轻触也能看到完整底色；松开按颜色过渡回落。
  static pressAnimation(pressed: boolean): AnimateParam {
    return pressed ? AnimationTokens.PRESS_IN_ANIMATION : AnimationTokens.COLOR_ANIMATION
  }

  // 复用角色参数并追加结束回调；共享 Token 不能被就地改写，ArkTS 也不支持对象展开。
  static withFinish(base: AnimateParam, onFinish: () => void): AnimateParam {
    return {
      duration: base.duration,
      curve: base.curve,
      onFinish: onFinish,
    }
  }

  // 强度条逐段级联：相邻段错开一档填充，避免五段同时闪变。
  static readonly STRENGTH_CASCADE_DELAY: number = 40
  // 智感握姿悬浮按钮：跨侧绕行与首次出场使用官方推荐的弹簧曲线。
  static readonly FAB_SIDE_MOVE_CURVE: ICurve = curves.interpolatingSpring(0, 1, 170, 17)
  static readonly FAB_FIRST_APPEAR_CURVE: ICurve = curves.interpolatingSpring(0, 1, 200, 17)
  static readonly CARD_ENTER_SCALE: number = 0.9
  static readonly CARD_EXIT_SCALE: number = 0.8
  static readonly FAVORITE_PRESS_SCALE: number = 0.88
  static readonly FAVORITE_BOUNCE_SCALE: number = 1.16
  // 图标按钮按下缩放：4% 是触感上限，再大就读成弹跳。
  static readonly ICON_PRESS_SCALE: number = 0.96
  // 解锁分屏外移时首页的开场缩放，与两片外移同帧并行。
  static readonly UNLOCK_HOME_REVEAL_SCALE: number = 0.98
  // 输入框尾随清除按钮显隐的缩放起点：与复选框勾选同一档，出现像被按下弹出。
  static readonly INPUT_CLEAR_SCALE: number = 0.6
  // 底部提示条出现上浮 / 消失下沉距离，单位 vp。
  static readonly BANNER_ENTER_OFFSET: number = 12
  static readonly BANNER_EXIT_OFFSET: number = 8
  // 校验失败抖动：左右各 6vp，四段往复共 300ms，沿用反馈曲线。
  static readonly SHAKE_OFFSET: number = 6
  static readonly SHAKE_DURATION: number = 300
  static readonly SHAKE_SEGMENT_DURATION: number = AnimationTokens.SHAKE_DURATION / 4
  static readonly SHAKE_SEGMENT: AnimateParam = {
    duration: AnimationTokens.SHAKE_SEGMENT_DURATION,
    curve: AnimationTokens.EASE_STATE,
  }
}
