import { AnimationTokens } from '@ohos/common'
import { HdsNavDestination } from '@kit.UIDesignKit'
import { DsButton, DsButtonVariant } from '../../components/DsButton'
import { DsControlSize } from '../../components/DsControlSize'
import { DsNotice, DsNoticeTone } from '../../components/DsNotice'
import { DsPageHeader } from '../../components/DsPageHeader'
import { dsNavPageTitleBarOptions } from '../../components/DsPageTitleBar'
import { DsTextLevel, DsTextTone, dsTextStyle } from '../../components/DsTextStyle'
import { EntryAvatar } from '../../components/EntryAvatar'
import { appRouter } from '../../navigation/AppRouter'
import { SecurityRiskDetailParam } from '../../navigation/RouteParams'
import { appSessionState } from '../../state/AppSessionState'
import { AppViewModel, appViewModel } from '../../viewmodel/AppViewModel'
import { EntryRepairTarget } from '../../viewmodel/EntryRepairTarget'
import { EntrySheetMode, entrySheetViewModel } from '../../viewmodel/EntrySheetViewModel'
import {
  EMPTY_SECURITY_RISK_DETAIL,
  issueTypeIcon,
  issueTypeLabel,
  securityViewModel,
  SecurityRiskAffectedRow,
  SecurityRiskDetail,
  SecurityRiskFinding,
  SecurityViewModel,
} from '../../viewmodel/SecurityViewModel'
import {
  riskActionLabel,
  riskCardColor,
  riskContentColor,
  riskExplanation,
  riskRepairTarget,
  severityLabel,
  severityTextTone,
} from './SecurityPresentation'

// 风险解释正文：13fp 按设计稿 150% 行高取 20。
const RISK_BODY_LINE_HEIGHT_VP: number = 20
// 条目摘要 88、风险图标 32；两侧留白由页面 16 栅格承担。
const ENTRY_SUMMARY_HEIGHT_VP: number = 88
const RISK_ICON_SIZE_VP: number = 32

// 风险详情：从一个条目出发展开本地审计的全部风险，修复入口进入条目编辑。
@ComponentV2
export struct RiskDetailPage {
  @Local private app: AppViewModel = appViewModel
  @Local private viewModel: SecurityViewModel = securityViewModel
  @Local private entryUuid: string = ''
  // 摘要、风险与受影响条目由 ViewModel 一次算好，页面只负责渲染。
  @Local private detail: SecurityRiskDetail = EMPTY_SECURITY_RISK_DETAIL
  private readonly scroller: Scroller = new Scroller()

  aboutToAppear(): void {
    const param: SecurityRiskDetailParam | undefined =
      appRouter.topParam() as SecurityRiskDetailParam | undefined
    this.entryUuid = param === undefined ? '' : param.entryUuid
    this.viewModel.refreshIfStale(this.app.revision)
    this.load()
  }

  @Monitor('app.revision')
  onVaultDataChanged(): void {
    // 编辑或删除条目后重新审计，再替换本页的风险与受影响条目。
    this.viewModel.refreshIfStale(this.app.revision)
    this.load()
  }

  @Computed
  get affectedNote(): Resource {
    return this.detail.reusedAffected
      ? $r('app.string.security_risk_affected_note_reused')
      : $r('app.string.security_risk_affected_note_duplicate')
  }

  private load(): void {
    this.detail = this.viewModel.detailForEntry(this.entryUuid)
  }

  private openPreview(entryUuid: string): void {
    if (appSessionState.vaultLocked || entrySheetViewModel.visible) {
      return
    }
    entrySheetViewModel.openEntry(entryUuid, EntrySheetMode.Preview)
  }

  private openEditor(target: EntryRepairTarget): void {
    if (appSessionState.vaultLocked || entrySheetViewModel.visible) {
      return
    }
    entrySheetViewModel.openEntry(this.entryUuid, EntrySheetMode.Edit, target)
  }

  @Builder
  private pageHeader() {
    DsPageHeader({
      title: $r('app.string.security_risk_detail_title'),
      showBack: true,
      onBack: () => appRouter.pop(),
    })
  }

  @Builder
  private affectedSection() {
    Column({ space: $r('app.float.ds_space_16') }) {
      Column({ space: $r('app.float.ds_space_16') }) {
        Text($r('app.string.security_risk_affected_section', this.detail.affected.length))
          .fontSize($r('app.float.ds_font_label_sm'))
          .fontWeight(600)
          .fontColor($r('app.color.ds_text_level_tertiary'))
          .width('100%')
        Text(this.affectedNote)
          .fontSize($r('app.float.ds_font_body_sm'))
          .lineHeight(18)
          .fontColor($r('app.color.ds_text_level_secondary'))
          .width('100%')
      }
      .width('100%')
      .padding({
        left: $r('app.float.ds_gutter'),
        right: $r('app.float.ds_gutter'),
      })
      .alignItems(HorizontalAlign.Start)

      // 行自身满宽，反馈底色才会像列表一样铺满整行；内容由行内 16 内边距回到栅格。
      Column() {
        ForEach(this.detail.affected, (row: SecurityRiskAffectedRow) => {
          RiskAffectedRow({
            title: row.title,
            groupPath: row.groupPath,
            avatarData: row.avatarData,
            onTap: () => this.openPreview(row.uuid),
          })
        }, (row: SecurityRiskAffectedRow) => `${row.uuid}:${this.viewModel.scannedAt}`)
      }
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private httpSection() {
    Column({ space: $r('app.float.ds_space_16') }) {
      Column({ space: $r('app.float.ds_space_xs') }) {
        Text($r('app.string.security_risk_url_label'))
          .fontSize($r('app.float.ds_font_label_sm'))
          .fontWeight(600)
          .fontColor($r('app.color.ds_text_level_tertiary'))
        Text(this.detail.url)
          .fontSize($r('app.float.ds_font_body'))
          .fontWeight(600)
          .fontColor($r('app.color.ds_text_primary'))
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)

      DsNotice({
        tone: DsNoticeTone.Default,
        title: $r('app.string.security_risk_repair_notice_title'),
        body: $r('app.string.security_risk_repair_notice_body'),
      })
    }
    .width('100%')
    .padding({
      left: $r('app.float.ds_gutter'),
      right: $r('app.float.ds_gutter'),
    })
  }

  @Builder
  private footerNote() {
    Text($r('app.string.security_risk_footer'))
      .width('100%')
      .fontSize($r('app.float.ds_font_label_sm'))
      .fontColor($r('app.color.ds_text_level_tertiary'))
      .textAlign(TextAlign.Center)
      .padding({
        left: $r('app.float.ds_gutter'),
        right: $r('app.float.ds_gutter'),
      })
  }

  // 插画素材待补：先用与设计稿同尺寸的占位，素材到位后换成 Image($r('app.media.security_empty_resolved'))。
  @Builder
  private resolvedIllustration() {
    Stack() {
      SymbolGlyph($r('app.string.symbol_check_circle'))
        .fontSize(40)
        .fontColor([$r('app.color.ds_text_primary')])
        .foregroundColor($r('app.color.ds_text_primary'))
    }
    .width($r('app.float.ds_empty_illustration_width'))
    .height($r('app.float.ds_empty_illustration_width'))
    .backgroundColor($r('app.color.ds_surface_low'))
  }

  @Builder
  private resolvedState() {
    Column({ space: $r('app.float.ds_space_16') }) {
      this.resolvedIllustration()

      Text($r('app.string.security_resolved_title'))
        .fontSize($r('app.float.ds_font_headline_md'))
        .fontWeight(600)
        .fontColor($r('app.color.ds_text_primary'))
        .textAlign(TextAlign.Center)

      Text($r('app.string.security_resolved_body'))
        .width(280)
        .fontSize($r('app.float.ds_font_body'))
        .lineHeight(20)
        .fontColor($r('app.color.ds_text_level_secondary'))
        .textAlign(TextAlign.Center)

      DsButton({
        label: $r('app.string.security_resolved_action'),
        onTap: () => appRouter.pop(),
      })
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .padding({
      left: $r('app.float.ds_space_24'),
      right: $r('app.float.ds_space_24'),
    })
  }

  build() {
    HdsNavDestination() {
      if (this.detail.resolved) {
        Column({ space: $r('app.float.ds_space_16') }) {
          RiskEntrySummary({
            title: this.detail.title,
            groupPath: this.detail.groupPath,
            meta: this.detail.meta,
            avatarData: this.detail.avatarData,
            onTap: () => this.openPreview(this.entryUuid),
          })
          this.resolvedState()
          this.footerNote()
        }
        .width('100%')
        .height('100%')
        .padding({
          top: $r('app.float.ds_space_16'),
          bottom: $r('app.float.ds_space_24'),
        })
        .alignItems(HorizontalAlign.Start)
        .onTouch(() => this.app.recordActivity())
      } else {
        Scroll(this.scroller) {
        Column({ space: $r('app.float.ds_space_16') }) {
          RiskEntrySummary({
            title: this.detail.title,
            groupPath: this.detail.groupPath,
            meta: this.detail.meta,
            avatarData: this.detail.avatarData,
            onTap: () => this.openPreview(this.entryUuid),
          })

          // 卡片与分区标题保持 16 栅格内缩；摘要与受影响条目在栅格外满宽。
          Column({ space: $r('app.float.ds_space_16') }) {
            Text($r('app.string.security_risk_section', this.detail.findings.length))
              .fontSize($r('app.float.ds_font_label_sm'))
              .fontWeight(600)
              .fontColor($r('app.color.ds_text_level_tertiary'))
              .width('100%')

            ForEach(this.detail.findings, (finding: SecurityRiskFinding) => {
              RiskFindingCard({
                finding: finding,
                onRepair: () => this.openEditor(riskRepairTarget(finding.type)),
              })
            }, (finding: SecurityRiskFinding) => `${finding.id}:${this.viewModel.scannedAt}`)
          }
          .width('100%')
          .padding({
            left: $r('app.float.ds_gutter'),
            right: $r('app.float.ds_gutter'),
          })
          .alignItems(HorizontalAlign.Start)

          if (this.detail.affected.length > 0) {
            this.affectedSection()
          }

          if (this.detail.hasHttp) {
            this.httpSection()
          }

          this.footerNote()
        }
        .width('100%')
        .constraintSize({ maxWidth: $r('app.float.content_max_width') })
        .padding({
          top: $r('app.float.ds_space_16'),
          bottom: $r('app.float.ds_space_24'),
        })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      // Scroll 的默认对齐会把矮内容垂直居中，这里明确贴顶。
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true, effectEdge: EffectEdge.START | EffectEdge.END })
      // 允许内容穿入标题栏下方，由标题栏材质模糊覆盖。
      .clip(false)
      .onTouch(() => this.app.recordActivity())
      }
    }
    .titleBar(dsNavPageTitleBarOptions((): void => this.pageHeader()))
    .bindToScrollable([this.scroller])
    .hideBackButton(true)
    .backgroundColor($r('app.color.ds_surface_canvas'))
  }
}

// 条目摘要：透明底、整卡可点，内容直接落在页面 16 栅格上。
@ComponentV2
struct RiskEntrySummary {
  @Param title: string = ''
  @Param groupPath: string = ''
  @Param meta: string = ''
  @Param avatarData: ArrayBuffer | undefined = undefined
  @Event onTap: () => void = () => {
  }
  @Local private hovered: boolean = false
  @Local private pressed: boolean = false

  build() {
    Row({ space: $r('app.float.ds_space_md') }) {
      EntryAvatar({
        title: this.title,
        avatarData: this.avatarData,
        avatarSize: $r('app.float.ds_entry_preview_avatar_size'),
        initialsFontSize: $r('app.float.ds_font_title_md'),
        initialsFontWeight: 600,
        square: true,
      })

      Column({ space: $r('app.float.ds_space_3') }) {
        Text(this.title)
          .fontSize($r('app.float.ds_font_title'))
          .fontWeight(600)
          .fontColor($r('app.color.ds_text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.groupPath.length > 0) {
          Text(this.groupPath)
            .fontSize($r('app.float.ds_font_body_sm'))
            .fontColor($r('app.color.ds_text_level_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (this.meta.length > 0) {
          Text(this.meta)
            .fontSize($r('app.float.ds_font_label_sm'))
            .fontColor($r('app.color.ds_text_level_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      SymbolGlyph($r('app.string.symbol_chevron_right'))
        .fontSize($r('app.float.ds_icon_md'))
        .fontColor([$r('app.color.ds_text_level_tertiary')])
        .foregroundColor($r('app.color.ds_text_level_tertiary'))
    }
    .width('100%')
    .height(ENTRY_SUMMARY_HEIGHT_VP)
    .padding({
      left: $r('app.float.ds_gutter'),
      right: $r('app.float.ds_gutter'),
    })
    // 静止态必须是实色画布：透明到实色插值会经过灰色，按压时闪两下。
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
    .onClick(() => this.onTap())
  }
}

// 受影响条目：与风险列表、保险库首页条目行同规格，行间不留缝。
@ComponentV2
struct RiskAffectedRow {
  @Param title: string = ''
  @Param groupPath: string = ''
  @Param avatarData: ArrayBuffer | undefined = undefined
  @Event onTap: () => void = () => {
  }
  @Local private hovered: boolean = false
  @Local private pressed: boolean = false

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
        Text(this.title)
          .fontSize($r('app.float.ds_font_title'))
          .fontWeight(600)
          .fontColor($r('app.color.ds_text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.groupPath.length > 0) {
          Text(this.groupPath)
            .fontSize($r('app.float.ds_font_body'))
            .fontColor($r('app.color.ds_text_level_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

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
    // 同摘要行：静止态用画布色，避免透明到实色的灰色过渡。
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
    .onClick(() => this.onTap())
  }
}

// 单条风险卡：底色即严重度；标题、证据值与正文同为主色，标签降到 60%。
@ComponentV2
struct RiskFindingCard {
  @Require @Param finding: SecurityRiskFinding
  @Event onRepair: () => void = () => {
  }

  @Computed
  get tone(): DsTextTone {
    return severityTextTone(this.finding.severity)
  }

  @Computed
  get cardColor(): ResourceColor {
    return riskCardColor(this.finding.severity)
  }

  @Computed
  get contentColor(): ResourceColor {
    return riskContentColor(this.finding.severity)
  }

  build() {
    Column({ space: $r('app.float.ds_space_md') }) {
      Row({ space: $r('app.float.ds_space_10') }) {
        Image(issueTypeIcon(this.finding.type, true))
          .draggable(false)
          .width(RISK_ICON_SIZE_VP)
          .height(RISK_ICON_SIZE_VP)
          .objectFit(ImageFit.Contain)
          .interpolation(ImageInterpolation.High)

        Text(issueTypeLabel(this.finding.type))
          .fontSize($r('app.float.ds_font_title'))
          .fontWeight(600)
          .attributeModifier(dsTextStyle(this.tone, DsTextLevel.Primary))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        Text(severityLabel(this.finding.severity))
          .fontSize($r('app.float.ds_font_label_sm'))
          .fontWeight(600)
          .attributeModifier(dsTextStyle(this.tone, DsTextLevel.Primary))
          .maxLines(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Column({ space: $r('app.float.ds_space_xs') }) {
        Text($r('app.string.security_risk_evidence'))
          .fontSize($r('app.float.ds_font_label_sm'))
          .fontWeight(600)
          .attributeModifier(dsTextStyle(this.tone, DsTextLevel.Tertiary))
        Text(this.finding.evidence)
          .fontSize($r('app.float.ds_font_body'))
          .fontWeight(600)
          .attributeModifier(dsTextStyle(this.tone, DsTextLevel.Primary))
          .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)

      Column({ space: $r('app.float.ds_space_xs') }) {
        Text($r('app.string.security_risk_explanation'))
          .fontSize($r('app.float.ds_font_label_sm'))
          .fontWeight(600)
          .attributeModifier(dsTextStyle(this.tone, DsTextLevel.Tertiary))
        Text(riskExplanation(this.finding.type))
          .fontSize($r('app.float.ds_font_body'))
          .lineHeight(RISK_BODY_LINE_HEIGHT_VP)
          .attributeModifier(dsTextStyle(this.tone, DsTextLevel.Primary))
          .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)

      DsButton({
        variant: DsButtonVariant.Text,
        buttonSize: DsControlSize.Small,
        fullWidth: true,
        label: riskActionLabel(this.finding.type),
        trailingIcon: $r('app.string.symbol_chevron_right'),
        iconSizeOverride: $r('app.float.ds_icon_xs'),
        iconColorOverride: this.contentColor,
        contentColorOverride: this.contentColor,
        labelFontSizeOverride: $r('app.float.ds_font_body'),
        labelWeightOverride: 600,
        onTap: () => this.onRepair(),
      })
    }
    .width('100%')
    .padding($r('app.float.ds_space_16'))
    .backgroundColor(this.cardColor)
    .alignItems(HorizontalAlign.Start)
  }
}

@Builder
export function riskDetailPageBuilder() {
  RiskDetailPage()
}
