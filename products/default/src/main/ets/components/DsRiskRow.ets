import { AnimationTokens } from '@ohos/common'
import { stageOneVaultStore } from '../model/StageOneVaultStore'
import { EntryAvatar } from './EntryAvatar'

export enum DsRiskRowTone {
  Severe,
  Warning,
  Hint,
}

// 安全中心风险行：一条目一行，严重度用文字表达，整行满宽承载悬停与按压反馈。
@ComponentV2
export struct DsRiskRow {
  @Param title: string = ''
  // 当前筛选下优先级最高的一条证据。
  @Param evidence: string = ''
  // 其余风险条数，0 时不显示计数。
  @Param moreCount: number = 0
  @Param timeText: string = ''
  @Param severityText: ResourceStr = ''
  @Param tone: DsRiskRowTone = DsRiskRowTone.Hint
  // 行首头像与保险库首页同规：有保存头像就显示图片，没有才回退首字母。
  @Param entryUuid: string = ''
  @Param hasAvatar: boolean = false
  // 数据版本变化（条目保存后 ++）时重新读取头像字节。
  @Param avatarVersion: number = 0
  @Event onRowClick: () => void = () => {
  }
  @Local private hovered: boolean = false
  @Local private pressed: boolean = false
  @Local private avatarData: ArrayBuffer | undefined = undefined

  aboutToAppear(): void {
    this.refreshAvatar()
  }

  @Monitor('entryUuid', 'avatarVersion')
  onAvatarSourceChanged(): void {
    this.refreshAvatar()
  }

  private refreshAvatar(): void {
    if (this.entryUuid.length === 0 || !this.hasAvatar) {
      this.avatarData = undefined
      return
    }
    this.avatarData = stageOneVaultStore.loadEntryAvatar(this.entryUuid)
  }

  private severityColor(): ResourceColor {
    switch (this.tone) {
      case DsRiskRowTone.Severe:
        return $r('app.color.ds_error')
      case DsRiskRowTone.Warning:
        return $r('app.color.ds_warning')
      default:
        return $r('app.color.ds_text_level_tertiary')
    }
  }

  build() {
    Row({ space: $r('app.float.ds_space_md') }) {
      EntryAvatar({
        title: this.title,
        avatarData: this.avatarData,
        avatarSize: $r('app.float.ds_entry_avatar_size'),
        initialsFontSize: $r('app.float.ds_font_label_sm'),
        initialsFontWeight: 600,
        square: true,
      })

      Column({ space: $r('app.float.ds_space_2') }) {
        Row({ space: $r('app.float.ds_space_sm') }) {
          Text(this.title)
            .fontSize($r('app.float.ds_font_title'))
            .fontWeight(600)
            .fontColor($r('app.color.ds_text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)

          Text(this.severityText)
            .fontSize($r('app.float.ds_font_label_sm'))
            .fontWeight(600)
            .fontColor(this.severityColor())
            .maxLines(1)
        }
        .width('100%')

        // 证据保持单行截断，计数紧跟证据，时间固定在行尾。
        Flex({ direction: FlexDirection.Row, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Center }) {
          Flex({ direction: FlexDirection.Row, alignItems: ItemAlign.Center }) {
            Text(this.evidence)
              .fontSize($r('app.float.ds_font_body_sm'))
              .fontColor($r('app.color.ds_text_level_secondary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .flexShrink(1)

            if (this.moreCount > 0) {
              Text(`+${this.moreCount}`)
                .fontSize($r('app.float.ds_font_label_sm'))
                .fontColor($r('app.color.ds_text_level_tertiary'))
                .maxLines(1)
                .flexShrink(0)
                .margin({ left: $r('app.float.ds_space_xs') })
            }
          }
          .flexShrink(1)

          if (this.timeText.length > 0) {
            Text(this.timeText)
              .fontSize($r('app.float.ds_font_label_sm'))
              .fontColor($r('app.color.ds_text_level_tertiary'))
              .maxLines(1)
              .flexShrink(0)
              .margin({ left: $r('app.float.ds_space_sm') })
          }
        }
        .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      // 与保险库首页条目行一致：行尾 24 箭头，三级文字色，随行垂直居中。
      SymbolGlyph($r('app.string.symbol_chevron_right'))
        .fontSize($r('app.float.ds_entry_action_icon'))
        .fontColor([$r('app.color.ds_text_level_tertiary')])
        .foregroundColor($r('app.color.ds_text_level_tertiary'))
    }
    .width('100%')
    .height($r('app.float.ds_entry_row_height'))
    .padding({
      left: $r('app.float.ds_gutter'),
      right: $r('app.float.ds_gutter'),
    })
    .backgroundColor(this.pressed
      ? $r('app.color.ds_surface_highest')
      : (this.hovered ? $r('app.color.ds_surface_hover') : $r('app.color.ds_surface_canvas')))
    .animation(AnimationTokens.FEEDBACK_ANIMATION)
    .onHover((isHover: boolean) => {
      this.hovered = isHover
    })
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Down) {
        this.pressed = true
        return
      }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressed = false
      }
    })
    .onClick(() => this.onRowClick())
  }
}
