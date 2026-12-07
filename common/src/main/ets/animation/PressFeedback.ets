// 按压手势的唯一实现：Down 置按下，Up / Cancel 复位。
// 禁用态立即清掉按下，避免按钮在动画中途被禁用时残留底色。
@ObservedV2
export class PressFeedback {
  @Trace pressed: boolean = false

  handle(event: TouchEvent, enabled: boolean = true): void {
    if (!enabled) {
      this.pressed = false
      return
    }
    if (event.type === TouchType.Down) {
      this.pressed = true
      return
    }
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.pressed = false
    }
  }

  reset(): void {
    this.pressed = false
  }
}
