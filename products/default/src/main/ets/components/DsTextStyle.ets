// 文字层级通用样式：主题基础色 + 透明度表达层级，不再定义次级颜色。
// 中性层级由 ds_text_level_secondary / ds_text_level_tertiary 两个 alpha Token 承载；
// error、warning、success 没有 alpha Token，直接在 on-*-container 上叠加透明度。
// 基础色随深浅色 Token 自动切换，透明度保持不变。
// 只能在组件节点上下文（build / @Builder）使用；@Extend / @Styles 是编译期样式，
// 没有节点可挂 AttributeModifier，会触发 createOrGetNode of undefined 崩溃，
// 这些位置改用 ds_text_level_secondary / ds_text_level_tertiary 透明度色资源。
export enum DsTextTone {
  Neutral,
  Error,
  Warning,
  Success,
}

export enum DsTextLevel {
  Primary,
  Secondary,
  Tertiary,
}

const SEMANTIC_OPACITY: number[] = [1, 0.8, 0.6]

function textColor(tone: DsTextTone, level: DsTextLevel): ResourceColor {
  if (tone === DsTextTone.Neutral) {
    switch (level) {
      case DsTextLevel.Secondary:
        return $r('app.color.ds_text_level_secondary')
      case DsTextLevel.Tertiary:
        return $r('app.color.ds_text_level_tertiary')
      default:
        return $r('app.color.ds_text_primary')
    }
  }
  switch (tone) {
    case DsTextTone.Error:
      return $r('app.color.ds_on_error_container')
    case DsTextTone.Warning:
      return $r('app.color.ds_on_warning_container')
    default:
      return $r('app.color.ds_on_success_container')
  }
}

function textOpacity(tone: DsTextTone, level: DsTextLevel): number | undefined {
  if (tone === DsTextTone.Neutral || level === DsTextLevel.Primary) {
    return undefined
  }
  return SEMANTIC_OPACITY[level]
}

class DsTextStyle implements AttributeModifier<TextAttribute> {
  private readonly color: ResourceColor
  private readonly opacity: number | undefined

  constructor(tone: DsTextTone, level: DsTextLevel) {
    this.color = textColor(tone, level)
    this.opacity = textOpacity(tone, level)
  }

  applyNormalAttribute(instance: TextAttribute): void {
    instance.fontColor(this.color)
    if (this.opacity !== undefined) {
      instance.opacity(this.opacity)
    }
  }
}

const TONES: DsTextTone[] = [DsTextTone.Neutral, DsTextTone.Error, DsTextTone.Warning, DsTextTone.Success]
const LEVELS: DsTextLevel[] = [DsTextLevel.Primary, DsTextLevel.Secondary, DsTextLevel.Tertiary]

const TEXT_STYLE_TABLE: DsTextStyle[][] = TONES.map((tone: DsTextTone) =>
  LEVELS.map((level: DsTextLevel) => new DsTextStyle(tone, level)))

export function dsTextStyle(tone: DsTextTone, level: DsTextLevel): AttributeModifier<TextAttribute> {
  return TEXT_STYLE_TABLE[tone][level]
}
