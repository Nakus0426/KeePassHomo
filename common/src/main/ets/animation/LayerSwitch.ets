import { UIContext, UIUtils } from '@kit.ArkUI'
import { AnimationTokens } from './AnimationTokens'

// 分组层级切换：旧层左移淡出，新层自反侧进入。
// 退场固定 200ms，入场走层级弹簧；两段串联不能都用弹簧，否则一次切换会拖到一秒以上。
@ObservedV2
export class LayerSwitch {
  @Trace offsetX: number = 0
  @Trace opacity: number = 1
  @Trace switching: boolean = false

  play(uiContext: UIContext, forward: boolean, offset: number, update: () => void,
    onFinish?: () => void): void {
    if (this.switching) {
      return
    }
    this.switching = true
    const enterParam: AnimateParam = AnimationTokens.withFinish(AnimationTokens.LAYER_ANIMATION, () => {
      this.switching = false
      onFinish?.()
    })
    const exitParam: AnimateParam = AnimationTokens.withFinish(AnimationTokens.EXIT_ANIMATION, () => {
      update()
      // 入场起点必须同步落到渲染树，否则入场动画起点仍是退场终点，新层会反向进入。
      UIUtils.applySync(() => this.offsetX = forward ? offset : -offset)
      uiContext.animateTo(enterParam, () => {
        this.offsetX = 0
        this.opacity = 1
      })
    })
    uiContext.animateTo(exitParam, () => {
      this.opacity = 0
      this.offsetX = forward ? -offset : offset
    })
  }
}
