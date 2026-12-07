import { AnimationTokens } from './AnimationTokens'

const SHRINK_SCALE: number = 0.78

@ObservedV2
export class BounceAnimator {
  @Trace scale: number = 1
  private animating: boolean = false

  // 收缩到最小点时回调 onShrunk；动画进行中重复调用被忽略。
  play(context: UIContext, onShrunk?: () => void): void {
    if (this.animating) {
      return
    }
    this.animating = true
    context.animateTo(AnimationTokens.withFinish(AnimationTokens.SMALL_ANIMATION, () => {
      onShrunk?.()
      context.animateTo(AnimationTokens.withFinish(AnimationTokens.PRESS_RELEASE_ANIMATION, () => {
        this.animating = false
      }), () => {
        this.scale = 1
      })
    }), () => {
      this.scale = SHRINK_SCALE
    })
  }
}
