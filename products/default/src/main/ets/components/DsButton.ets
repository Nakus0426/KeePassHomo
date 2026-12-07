import { LengthMetrics } from '@kit.ArkUI'
import { ResUtil } from '@pura/harmony-utils'
import { AnimationTokens, PressFeedback } from '@ohos/common'
import { DsControlSize } from './DsControlSize'
import { DsColorLadder } from './DsColorLadder'
import { DsLoadingIndicator, DsLoadingIndicatorSize } from './DsLoadingIndicator'

export enum DsButtonVariant {
  Filled = 'filled',
  Dashed = 'dashed',
  Text = 'text',
}

export enum DsButtonTone {
  Primary = 'primary',
  Success = 'success',
  Warning = 'warning',
  Error = 'error',
  Default = 'default',
  // 次级实心按钮：面底比 Default 低一档，用于同排的次要动作。
  Tonal = 'tonal',
}

const LABEL_LETTER_SPACING: number = 0.2
// 设计稿虚线节奏 6 / 6.25，ArkUI 默认 Dashed 无法指定节奏。
const DASH_WIDTH: LengthMetrics = LengthMetrics.vp(6)
const DASH_GAP: LengthMetrics = LengthMetrics.vp(6.25)
const LOADING_TRANSITION: TransitionEffect = TransitionEffect.OPACITY.animation(AnimationTokens.SMALL_ANIMATION)

interface DsButtonToneColors {
  base: ResourceColor
  hover: ResourceColor
  press: ResourceColor
  onColor: ResourceColor
}

@ComponentV2
export struct DsButton {
  @Param label: ResourceStr = ''
  @Param variant: DsButtonVariant = DsButtonVariant.Filled
  @Param tone: DsButtonTone = DsButtonTone.Primary
  // 不能命名为 size：与 CustomComponent.size() 冲突。
  @Param buttonSize: DsControlSize = DsControlSize.Medium
  // 仅 iconOnly 用；覆盖按钮边长，供图标框等非标准尺寸使用。
  @Param controlHeightOverride: Length | undefined = undefined
  // Small 文本态默认 8vp；设计稿行内文本按钮要求与实心态一致的 12vp。
  @Param horizontalPaddingOverride: Resource | undefined = undefined
  @Param leadingIcon: Resource | undefined = undefined
  @Param trailingIcon: Resource | undefined = undefined
  @Param fullWidth: boolean = false
  @Param disabled: boolean = false
  // 进行中：可见内容整块替换为加载指示器、宽度锁定并阻断点击；调用方按延时门控制显示时机。
  @Param loading: boolean = false
  @Param iconOnly: boolean = false
  @Param iconSizeOverride: Resource | undefined = undefined
  @Param iconColorOverride: ResourceColor | undefined = undefined
  // 仅覆盖实心态常态面底；hover / press 仍按 tone 取反馈色。
  @Param backgroundColorOverride: ResourceColor | undefined = undefined
  // 仅覆盖内容色，用于语义容器底色上的深色文字。
  @Param contentColorOverride: ResourceColor | undefined = undefined
  @Param labelFontSizeOverride: Resource | undefined = undefined
  @Param labelWeightOverride: FontWeight | undefined = undefined
  // 不能命名为 accessibilityText：与同名通用属性方法冲突；仅无可见文本时使用。
  @Param accessibilityLabel: string = ''
  @Param accessibilityLabelResource: Resource | undefined = undefined
  // 插槽内容默认继承按钮内容色；提供后替代 label。
  @BuilderParam contentBuilder?: () => void
  // 菜单必须挂在按钮自身的节点上：自定义组件没有节点，外层包一层也收不到点击。
  @Param menu: CustomBuilder | MenuElement[] | undefined = undefined
  // 跨组件传入的菜单 builder 走 @BuilderParam：@Param 会丢失声明处的 this，菜单打不开。
  @BuilderParam menuBuilder?: () => void
  // 自绘菜单（DsContextMenu）必须同时传菜单选项，否则系统默认圆角与面底会露出来。
  @Param menuOptions: MenuOptions | undefined = undefined
  @Event onTap: () => void = () => {
  }

  @Local private hovered: boolean = false
  private readonly press: PressFeedback = new PressFeedback()
  // 进入加载前实测的宽度；加载时按钮盒子保持不变。
  @Local private idleWidth: number = 0

  private static readonly TONE_TABLE: Record<string, DsButtonToneColors> = {
    'primary': {
      base: DsColorLadder.PRIMARY.base,
      hover: DsColorLadder.PRIMARY.hover,
      press: DsColorLadder.PRIMARY.press,
      onColor: DsColorLadder.PRIMARY.onColor,
    },
    'success': {
      base: $r('app.color.ds_success'),
      hover: $r('app.color.ds_success_hover'),
      press: $r('app.color.ds_success_press'),
      onColor: $r('app.color.ds_on_primary'),
    },
    'warning': {
      base: $r('app.color.ds_warning'),
      hover: $r('app.color.ds_warning_hover'),
      press: $r('app.color.ds_warning_press'),
      onColor: $r('app.color.ds_on_primary'),
    },
    'error': {
      base: $r('app.color.ds_error'),
      hover: $r('app.color.ds_error_hover'),
      press: $r('app.color.ds_error_press'),
      onColor: $r('app.color.ds_on_primary'),
    },
    'default': {
      base: $r('app.color.ds_surface_highest'),
      hover: $r('app.color.ds_default_hover'),
      press: $r('app.color.ds_default_press'),
      onColor: $r('app.color.ds_text_primary'),
    },
    'tonal': {
      base: $r('app.color.ds_surface_high'),
      hover: $r('app.color.ds_default_hover'),
      press: $r('app.color.ds_default_press'),
      onColor: $r('app.color.ds_text_primary'),
    },
  }

  @Monitor('disabled', 'loading')
  onDisabledChanged(): void {
    if (this.disabled || this.loading) {
      this.hovered = false
      this.press.reset()
    }
  }

  @Computed
  get toneBaseColor(): ResourceColor {
    return DsButton.TONE_TABLE[this.tone]!.base
  }

  @Computed
  get toneHoverColor(): ResourceColor {
    return DsButton.TONE_TABLE[this.tone]!.hover
  }

  @Computed
  get tonePressColor(): ResourceColor {
    return DsButton.TONE_TABLE[this.tone]!.press
  }

  @Computed
  get fillColor(): ResourceColor {
    if (this.variant !== DsButtonVariant.Filled) {
      if (this.disabled || this.loading) {
        return Color.Transparent
      }
      if (this.press.pressed) {
        return DsColorLadder.RING_MUTED
      }
      if (this.hovered) {
        return DsColorLadder.RING_SUBTLE
      }
      return Color.Transparent
    }
    if (this.loading) {
      return this.backgroundColorOverride ?? this.toneBaseColor
    }
    if (this.disabled) {
      return this.backgroundColorOverride ?? $r('app.color.ds_surface_inset')
    }
    if (this.press.pressed) {
      return this.tonePressColor
    }
    if (this.hovered) {
      return this.toneHoverColor
    }
    return this.backgroundColorOverride ?? this.toneBaseColor
  }

  @Computed
  get buttonBorderColor(): ResourceColor {
    if (this.variant !== DsButtonVariant.Dashed) {
      return Color.Transparent
    }
    if (this.disabled) {
      return $r('app.color.ds_outline_variant')
    }
    return this.tone === DsButtonTone.Default || this.tone === DsButtonTone.Tonal
      ? $r('app.color.ds_outline') : this.toneBaseColor
  }

  @Computed
  get buttonBorderWidth(): Length {
    return this.variant === DsButtonVariant.Dashed ? $r('app.float.ds_border_width') : 0
  }

  @Computed
  get contentColor(): ResourceColor {
    if (this.disabled && !this.loading) {
      return $r('app.color.ds_text_disabled')
    }
    if (this.contentColorOverride !== undefined) {
      return this.contentColorOverride
    }
    if (this.variant === DsButtonVariant.Filled) {
      return DsButton.TONE_TABLE[this.tone]!.onColor
    }
    return this.tone === DsButtonTone.Default || this.tone === DsButtonTone.Tonal
      ? $r('app.color.ds_text_level_secondary') : this.toneBaseColor
  }

  @Computed
  get controlHeight(): Length {
    if (this.controlHeightOverride !== undefined) {
      return this.controlHeightOverride
    }
    switch (this.buttonSize) {
      case DsControlSize.Large:
        return $r('app.float.ds_cta_height')
      case DsControlSize.Small:
        return $r('app.float.ds_button_small_height')
      default:
        return $r('app.float.ds_button_height')
    }
  }

  @Computed
  get labelSize(): Resource {
    if (this.labelFontSizeOverride !== undefined) {
      return this.labelFontSizeOverride
    }
    switch (this.buttonSize) {
      case DsControlSize.Large:
        return $r('app.float.ds_font_title')
      case DsControlSize.Small:
        return $r('app.float.ds_font_label_sm')
      default:
        return $r('app.float.ds_font_body')
    }
  }

  @Computed
  get iconSize(): Resource {
    if (this.iconSizeOverride !== undefined) {
      return this.iconSizeOverride
    }
    switch (this.buttonSize) {
      case DsControlSize.Large:
        return $r('app.float.ds_icon_md')
      case DsControlSize.Small:
        return $r('app.float.ds_icon_xs')
      default:
        return $r('app.float.ds_icon_sm')
    }
  }

  @Computed
  get iconColor(): ResourceColor {
    if (this.disabled && !this.loading) {
      return $r('app.color.ds_text_disabled')
    }
    return this.iconColorOverride ?? this.contentColor
  }

  @Computed
  get contentGap(): Resource {
    return this.buttonSize === DsControlSize.Small ? $r('app.float.ds_space_6') : $r('app.float.ds_space_sm')
  }

  @Computed
  get horizontalPadding(): Length {
    if (this.iconOnly) {
      return 0
    }
    if (this.horizontalPaddingOverride !== undefined) {
      return this.horizontalPaddingOverride
    }
    switch (this.buttonSize) {
      case DsControlSize.Large:
        switch (this.variant) {
          case DsButtonVariant.Filled:
            return $r('app.float.ds_space_24')
          case DsButtonVariant.Dashed:
            return $r('app.float.ds_space_lg')
          default:
            return $r('app.float.ds_space_16')
        }
      case DsControlSize.Small:
        return this.variant === DsButtonVariant.Text
          ? $r('app.float.ds_space_sm') : $r('app.float.ds_space_md')
      default:
        switch (this.variant) {
          case DsButtonVariant.Filled:
            return $r('app.float.ds_space_lg')
          case DsButtonVariant.Dashed:
            return $r('app.float.ds_space_16')
          default:
            return $r('app.float.ds_space_md')
        }
    }
  }

  @Computed
  get buttonWidth(): Length {
    if (this.iconOnly) {
      return this.controlHeight
    }
    if (this.fullWidth) {
      return '100%'
    }
    if (this.loading && this.idleWidth > 0) {
      return this.idleWidth
    }
    return 'auto'
  }

  @Computed
  get loadingIndicatorSize(): DsLoadingIndicatorSize {
    if (this.iconOnly) {
      return DsLoadingIndicatorSize.Small
    }
    switch (this.buttonSize) {
      case DsControlSize.Large:
        return DsLoadingIndicatorSize.Large
      case DsControlSize.Small:
        return DsLoadingIndicatorSize.Small
      default:
        return DsLoadingIndicatorSize.Medium
    }
  }

  @Computed
  get effectiveAccessibilityLabel(): string {
    if (this.accessibilityLabelResource !== undefined) {
      return ResUtil.getStringSync(this.accessibilityLabelResource)
    }
    return this.accessibilityLabel
  }

  @Computed
  get iconPressed(): boolean {
    return this.iconOnly && this.press.pressed
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Row({ space: this.contentGap }) {
        if (this.leadingIcon !== undefined) {
          SymbolGlyph(this.leadingIcon)
            .fontColor([this.iconColor])
            .foregroundColor(this.iconColor)
            .animation(AnimationTokens.pressAnimation(this.press.pressed))
            .fontSize(this.iconSize)
        }
        if (this.contentBuilder !== undefined) {
          this.contentBuilder()
        } else if (!this.iconOnly) {
          Text(this.label)
            .fontColor(this.contentColor)
            .animation(AnimationTokens.pressAnimation(this.press.pressed))
            .fontSize(this.labelSize)
            .fontWeight(this.labelWeightOverride ?? 600)
            .letterSpacing(LABEL_LETTER_SPACING)
            .maxLines(1)
        }
        if (this.trailingIcon !== undefined) {
          SymbolGlyph(this.trailingIcon)
            .fontColor([this.iconColor])
            .foregroundColor(this.iconColor)
            .animation(AnimationTokens.pressAnimation(this.press.pressed))
            .fontSize(this.iconSize)
        }
      }
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      // 加载时只隐藏可见内容，宽度仍由它撑住。
      .opacity(this.loading ? 0 : 1)
      .animation(AnimationTokens.SMALL_ANIMATION)
      .accessibilityLevel(this.loading ? 'no-hide-descendants' : 'auto')

      if (this.loading) {
        Row() {
          DsLoadingIndicator({
            indicatorSize: this.loadingIndicatorSize,
            colorOverride: this.contentColor,
          })
        }
        .transition(LOADING_TRANSITION)
      }
    }
    .backgroundColor(this.fillColor)
    .border({
      width: this.buttonBorderWidth,
      color: this.buttonBorderColor,
      style: BorderStyle.Dashed,
      dashWidth: DASH_WIDTH,
      dashGap: DASH_GAP,
    })
    .foregroundColor(this.contentColor)
    .animation(AnimationTokens.pressAnimation(this.press.pressed))
    // 图标按钮按下时收缩 4%，松开由弹簧回位；文字按钮与实心按钮不加缩放。
    .scale({
      x: this.iconPressed ? AnimationTokens.ICON_PRESS_SCALE : 1,
      y: this.iconPressed ? AnimationTokens.ICON_PRESS_SCALE : 1,
    })
    .animation(this.iconPressed
      ? AnimationTokens.PRESS_IN_ANIMATION
      : AnimationTokens.PRESS_RELEASE_ANIMATION)
    .width(this.buttonWidth)
    .height(this.controlHeight)
    .padding({ left: this.horizontalPadding, right: this.horizontalPadding })
    .enabled(!this.disabled)
    .accessibilityText(this.effectiveAccessibilityLabel)
    .onAreaChange((_oldValue: Area, newValue: Area) => {
      if (!this.loading && !this.fullWidth && !this.iconOnly
        && typeof newValue.width === 'number' && newValue.width !== this.idleWidth) {
        this.idleWidth = newValue.width
      }
    })
    .onHover((isHover: boolean) => {
      if (this.disabled || this.loading) {
        return
      }
      this.hovered = isHover
    })
    .onTouch((event: TouchEvent) => this.press.handle(event, !this.disabled && !this.loading))
    .onClick(() => {
      if (!this.disabled && !this.loading) {
        this.onTap()
      }
    })
    .hitTestBehavior(this.disabled || this.loading ? HitTestMode.None : HitTestMode.Default)
    .bindMenu(this.menuBuilder !== undefined ? this.menuBuilder : this.menu, this.menuOptions)
  }
}
