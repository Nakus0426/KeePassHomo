import { AuditSeverity } from '@ohos/common'
import { AnimationTokens } from '@ohos/common'
import { SecurityCategoryRow } from '../../viewmodel/SecurityViewModel'

// 设计稿：卡宽 175、高 99（内边距 12 + 图标 32 + 8 + 标题 18 + 2 + 副标题 15 + 12）。
export const SECURITY_CATEGORY_CARD_HEIGHT_VP: number = 99
// 行高按设计稿取整，卡高 99 才装得下：15fp → 18，12fp → 15。
const CARD_TITLE_LINE_HEIGHT_VP: number = 18
const CARD_SUBTITLE_LINE_HEIGHT_VP: number = 15
// 多色插画图标按 32 渲染，20 会让细节糊成一团。
const CARD_ICON_SIZE_VP: number = 32

// 分类卡：底色即严重度，无标签。0 项与未检测走中性底，不响应点按。
@ComponentV2
export struct SecurityCategoryCard {
  @Require @Param row: SecurityCategoryRow
  @Event onSelect: () => void = () => {
  }

  @Local private hovered: boolean = false
  @Local private pressed: boolean = false

  @Computed
  get tone(): AuditSeverity | undefined {
    return this.row.enabled ? this.row.severity : undefined
  }

  @Computed
  get baseColor(): ResourceColor {
    switch (this.tone) {
      case AuditSeverity.Critical:
        return $r('app.color.ds_error_container')
      case AuditSeverity.Warning:
        return $r('app.color.ds_warning_container')
      case AuditSeverity.Hint:
        return $r('app.color.ds_surface_high')
      default:
        return $r('app.color.ds_surface_low')
    }
  }

  @Computed
  get titleColor(): ResourceColor {
    switch (this.tone) {
      case AuditSeverity.Critical:
        return $r('app.color.ds_on_error_container')
      case AuditSeverity.Warning:
        return $r('app.color.ds_on_warning_container')
      default:
        return $r('app.color.ds_text_primary')
    }
  }

  @Computed
  get subtitleColor(): ResourceColor {
    switch (this.tone) {
      case AuditSeverity.Critical:
        return $r('app.color.ds_on_error_container')
      case AuditSeverity.Warning:
        return $r('app.color.ds_on_warning_container')
      default:
        return $r('app.color.ds_text_tertiary')
    }
  }

  // 反馈只叠遮罩，保留底色语义：悬停 $overlay-subtle、按压 $overlay-muted。
  @Computed
  get overlayColor(): ResourceColor {
    if (!this.row.enabled) {
      return Color.Transparent
    }
    if (this.pressed) {
      return $r('app.color.ds_overlay_muted')
    }
    if (this.hovered) {
      return $r('app.color.ds_overlay_subtle')
    }
    return Color.Transparent
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Row()
        .width('100%')
        .height('100%')
        .backgroundColor(this.overlayColor)
        .animation(AnimationTokens.FEEDBACK_ANIMATION)
        .hitTestBehavior(HitTestMode.None)

      Column({ space: $r('app.float.ds_space_sm') }) {
        // 图标自带语义色：同一张图分「语义色 / 中性」两套，由 ViewModel 按启用状态选。
        Image(this.row.icon)
          .draggable(false)
          .width(CARD_ICON_SIZE_VP)
          .height(CARD_ICON_SIZE_VP)
          .objectFit(ImageFit.Contain)
          .interpolation(ImageInterpolation.High)

        Column({ space: $r('app.float.ds_space_2') }) {
          Text(this.row.name)
            .fontSize($r('app.float.ds_font_title'))
            .fontWeight(600)
            .lineHeight(CARD_TITLE_LINE_HEIGHT_VP)
            .fontColor(this.titleColor)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.row.countText)
            .fontSize($r('app.float.ds_font_body_sm'))
            .lineHeight(CARD_SUBTITLE_LINE_HEIGHT_VP)
            .fontColor(this.subtitleColor)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding($r('app.float.ds_space_md'))
    }
    .width('100%')
    .height(SECURITY_CATEGORY_CARD_HEIGHT_VP)
    .backgroundColor(this.baseColor)
    .animation(AnimationTokens.FEEDBACK_ANIMATION)
    .onHover((isHover: boolean) => {
      if (this.row.enabled) {
        this.hovered = isHover
      }
    })
    .onTouch((event: TouchEvent) => {
      if (!this.row.enabled) {
        return
      }
      if (event.type === TouchType.Down) {
        this.pressed = true
        return
      }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressed = false
      }
    })
    .onClick(() => {
      if (this.row.enabled) {
        this.onSelect()
      }
    })
    .hitTestBehavior(this.row.enabled ? HitTestMode.Default : HitTestMode.None)
  }
}
