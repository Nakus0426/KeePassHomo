import { UIContext } from '@kit.ArkUI'
import { AnimationTokens, AuditIssueType, DelayedVisibility, measureVp } from '@ohos/common'
import { DsButton, DsButtonTone, DsButtonVariant } from '../../components/DsButton'
import { DS_PAGE_HEADER_HEIGHT_VP } from '../../components/DsPageHeader'
import { DsNotice, DsNoticeTone } from '../../components/DsNotice'
import { DsTag, DsTagSize, DsTagTone } from '../../components/DsTag'
import { DsToastHost } from '../../components/DsToast'
import { ROUTE_SECURITY_RISKS } from '../../constants/RouteConstants'
import { TAB_BAR_FLOAT_TOP_INSET_VP } from '../../constants/TabBarMetrics'
import { appRouter } from '../../navigation/AppRouter'
import { SecurityRiskListParam } from '../../navigation/RouteParams'
import { immersiveLayoutState, ImmersiveLayoutState } from '../../state/ImmersiveLayoutState'
import { AppViewModel, appViewModel } from '../../viewmodel/AppViewModel'
import {
  SecurityCategoryRow,
  securityViewModel,
  SecurityOverviewState,
  SecurityViewModel,
} from '../../viewmodel/SecurityViewModel'
import { relativeTime } from './SecurityPresentation'
import { SecurityCategoryCard } from './SecurityCategoryCard'

// 评分卡不锁高，由内容撑出 204：16 内边距 × 2 + 58 评分行 + 4 强度条 + 18 元信息行
// + 44 重新检测 + 16 间距 × 3。元信息 12fp 按设计稿 150% 行高取 18。
const SCORE_META_LINE_HEIGHT_VP: number = 18
const METER_SEGMENTS: number[] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]

// 分数分档：标签与语气共用同一档位，90 优秀 / 70 良好 / 40 需改进 / 其余高风险。
enum SecurityLevel {
  Excellent,
  Good,
  NeedsImprovement,
  HighRisk,
}

function levelOf(score: number): SecurityLevel {
  if (score >= 90) {
    return SecurityLevel.Excellent
  }
  if (score >= 70) {
    return SecurityLevel.Good
  }
  if (score >= 40) {
    return SecurityLevel.NeedsImprovement
  }
  return SecurityLevel.HighRisk
}
// 失败提示在内容流中就地出现/消失：轻微位移 + 淡入淡出，与 WebDAV 状态条同一过渡。
const NOTICE_TRANSITION: TransitionEffect = TransitionEffect.asymmetric(
  TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: AnimationTokens.BANNER_ENTER_OFFSET }))
    .animation({
      duration: AnimationTokens.STATE_TRANSITION_DURATION,
      curve: AnimationTokens.STATE_TRANSITION_CURVE,
    }),
  TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: AnimationTokens.BANNER_EXIT_OFFSET }))
    .animation({
      duration: AnimationTokens.STATE_TRANSITION_DURATION,
      curve: AnimationTokens.STATE_TRANSITION_CURVE,
    }),
)

@ComponentV2
export struct SecurityPage {
  @Local private app: AppViewModel = appViewModel
  @Local private viewModel: SecurityViewModel = securityViewModel
  @Local private immersiveLayout: ImmersiveLayoutState = immersiveLayoutState
  @Local private loadingGate: DelayedVisibility = new DelayedVisibility()

  aboutToAppear(): void {
    this.scan(false)
  }

  aboutToDisappear(): void {
    this.loadingGate.dispose()
  }

  // 条目增删改、解锁与切回安全中心都通过 revision 驱动重扫；本地审计为毫秒级。
  @Monitor('app.revision')
  onVaultDataChanged(): void {
    this.scan(true)
  }

  // 加载态走延时门：扫描超过 400ms 才显示，本地审计不会触发。
  // 失败提示的插入/移除会改变下方布局，放进 animateTo 让内容位移与提示过渡一起播。
  // 只有用户手动重新检测才播结果 toast；进入页面和 revision 触发的后台扫描保持安静。
  private scan(animated: boolean, notifyResult: boolean = false): void {
    this.loadingGate.setActive(true)
    // 手动重新检测强制重扫；revision 触发的后台扫描复用同一版本已有的结果。
    const refresh: () => void = (): void => {
      if (notifyResult) {
        this.viewModel.refresh()
      } else {
        this.viewModel.refreshIfStale(this.app.revision)
      }
    }
    if (animated) {
      this.getUIContext().animateTo(AnimationTokens.FEEDBACK_ANIMATION, refresh)
    } else {
      refresh()
    }
    this.loadingGate.setActive(false)
    if (notifyResult && this.viewModel.state !== SecurityOverviewState.Failed) {
      DsToastHost.show(this.getUIContext(), this.viewModel.totalFindings > 0
        ? $r('app.string.security_rescan_found', this.viewModel.totalFindings)
        : $r('app.string.security_rescan_clear'))
    }
  }

  @Computed
  get topOffset(): number {
    const uiContext: UIContext = this.getUIContext()
    return uiContext.px2vp(this.immersiveLayout.topAvoidAreaHeightPx) +
      DS_PAGE_HEADER_HEIGHT_VP + measureVp(uiContext, $r('app.float.ds_space_sm'))
  }

  // 滚到底部时，「查看全部风险」到导航栏的留白与它到网格的 10 一致。
  @Computed
  get bottomInset(): number {
    return TAB_BAR_FLOAT_TOP_INSET_VP + measureVp(this.getUIContext(), $r('app.float.ds_space_10'))
  }

  @Computed
  get levelLabel(): Resource {
    switch (levelOf(this.viewModel.score)) {
      case SecurityLevel.Excellent:
        return $r('app.string.security_level_excellent')
      case SecurityLevel.Good:
        return $r('app.string.security_level_good')
      case SecurityLevel.NeedsImprovement:
        return $r('app.string.security_level_needs_improvement')
      default:
        return $r('app.string.security_level_high_risk')
    }
  }

  @Computed
  get levelTone(): DsTagTone {
    switch (levelOf(this.viewModel.score)) {
      case SecurityLevel.Excellent:
        return DsTagTone.Success
      case SecurityLevel.Good:
        return DsTagTone.Default
      case SecurityLevel.NeedsImprovement:
        return DsTagTone.Warning
      default:
        return DsTagTone.Error
    }
  }

  @Computed
  get filledSegments(): number {
    return Math.round(this.viewModel.score / 10)
  }

  @Computed
  get scanMeta(): ResourceStr {
    return $r('app.string.security_scan_meta', relativeTime(this.viewModel.scannedAt, Date.now()),
      this.viewModel.scannedEntries)
  }

  private openRiskList(type: AuditIssueType | undefined): void {
    const param: SecurityRiskListParam = { type: type === undefined ? '' : type }
    appRouter.push(ROUTE_SECURITY_RISKS, param)
  }

  @LocalBuilder
  private scoreCard() {
    Column({ space: $r('app.float.ds_space_16') }) {
      Row() {
        Row({ space: $r('app.float.ds_space_6') }) {
          Text(`${this.viewModel.score}`)
            .fontSize($r('app.float.ds_font_display_xl'))
            .fontWeight(600)
            .fontColor($r('app.color.ds_text_primary'))
          Text($r('app.string.security_score_unit'))
            .fontSize($r('app.float.ds_font_body'))
            .fontColor($r('app.color.ds_text_level_tertiary'))
        }
        .layoutWeight(1)
        // 设计稿里 / 100 与分数数字垂直居中，不是贴底。
        .alignItems(VerticalAlign.Center)

        DsTag({
          text: this.levelLabel,
          tone: this.levelTone,
          tagSize: DsTagSize.Medium,
        })
      }
      .width('100%')
      .height(58)
      .alignItems(VerticalAlign.Center)

      Row({ space: $r('app.float.ds_space_xs') }) {
        ForEach(METER_SEGMENTS, (index: number) => {
          Row()
            .height(4)
            .layoutWeight(1)
            .backgroundColor(index < this.filledSegments
              ? $r('app.color.ds_primary') : $r('app.color.ds_surface_highest'))
            // 分数变化时逐段淡变，不硬切，增减方向靠变化段的位置体现。
            .animation(AnimationTokens.FEEDBACK_ANIMATION)
        }, (index: number) => index.toString())
      }
      .width('100%')

      Text(this.scanMeta)
        .width('100%')
        .fontSize($r('app.float.ds_font_body_sm'))
        .lineHeight(SCORE_META_LINE_HEIGHT_VP)
        .fontColor($r('app.color.ds_text_level_tertiary'))
        .maxLines(1)

      DsButton({
        label: $r('app.string.security_rescan'),
        variant: DsButtonVariant.Text,
        trailingIcon: $r('app.string.symbol_refresh'),
        fullWidth: true,
        loading: this.loadingGate.visible,
        onTap: () => {
          this.scan(true, true)
          this.app.recordActivity()
        },
      })
    }
    .width('100%')
    .padding($r('app.float.ds_gutter'))
    .backgroundColor($r('app.color.ds_surface_low'))
  }

  // 两列网格：每行两张卡，行内等分宽度，8 间距。
  @Computed
  get categoryRows(): SecurityCategoryRow[][] {
    const rows: SecurityCategoryRow[][] = []
    for (let index: number = 0; index < this.viewModel.categories.length; index += 2) {
      rows.push(this.viewModel.categories.slice(index, index + 2))
    }
    return rows
  }

  @LocalBuilder
  private categoryRow(pair: SecurityCategoryRow[]) {
    Row({ space: $r('app.float.ds_space_10') }) {
      ForEach(pair, (row: SecurityCategoryRow) => {
        SecurityCategoryCard({
          row: row,
          onSelect: () => this.openRiskList(row.type),
        })
          .layoutWeight(1)
      }, (row: SecurityCategoryRow) => `${row.type}:${this.viewModel.scannedAt}`)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @LocalBuilder
  private allRisksRow() {
    Row({ space: $r('app.float.ds_space_xs') }) {
      Text($r('app.string.security_view_all_risks', this.viewModel.totalFindings))
        .fontSize($r('app.float.ds_font_body'))
        .fontWeight(600)
        .fontColor($r('app.color.ds_text_primary'))
      SymbolGlyph($r('app.string.symbol_chevron_right'))
        .fontSize($r('app.float.ds_icon_sm'))
        .fontColor([$r('app.color.ds_text_level_secondary')])
        .foregroundColor($r('app.color.ds_text_level_secondary'))
    }
    .width('100%')
    .height(28)
    .justifyContent(FlexAlign.Center)
    .onClick(() => this.openRiskList(undefined))
  }

  @LocalBuilder
  private emptyState() {
    Column({ space: $r('app.float.ds_space_md') }) {
      // 安全中心专用的「风险条目为空」插画，104 宽、按原比例 Contain。
      Image($r('app.media.security_empty_risks'))
        .draggable(false)
        .width($r('app.float.ds_empty_illustration_width'))
        .aspectRatio(715 / 754)
        .objectFit(ImageFit.Contain)
      Text($r('app.string.security_empty_title'))
        .fontSize($r('app.float.ds_font_headline_md'))
        .fontWeight(600)
        .fontColor($r('app.color.ds_text_primary'))
      Text($r('app.string.security_empty_body'))
        .fontSize($r('app.float.ds_font_body'))
        .lineHeight($r('app.float.ds_font_body'))
        .fontColor($r('app.color.ds_text_level_secondary'))
        .textAlign(TextAlign.Center)
        .width('80%')
      DsButton({
        label: $r('app.string.new_entry'),
        trailingIcon: $r('app.string.symbol_add'),
        tone: DsButtonTone.Default,
        onTap: () => this.app.requestNewEntry(),
      })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .padding({
      top: this.topOffset,
      left: $r('app.float.ds_gutter'),
      right: $r('app.float.ds_gutter'),
      bottom: TAB_BAR_FLOAT_TOP_INSET_VP,
    })
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      if (this.viewModel.state === SecurityOverviewState.Empty) {
        this.emptyState()
      } else {
        Scroll() {
          Column({ space: $r('app.float.ds_space_10') }) {
            if (this.viewModel.state === SecurityOverviewState.Failed) {
              Column() {
                DsNotice({
                  tone: DsNoticeTone.Error,
                  title: $r('app.string.security_scan_failed'),
                })
              }
              .width('100%')
              .transition(NOTICE_TRANSITION)
            }
            this.scoreCard()
            Column({ space: $r('app.float.ds_space_10') }) {
              // key 必须带扫描版本：按 index 复用会让重新检测后的计数、严重度和可点态停在旧值。
              ForEach(this.categoryRows, (pair: SecurityCategoryRow[], index: number) => {
                this.categoryRow(pair)
              }, (pair: SecurityCategoryRow[], index: number) => `${index}:${this.viewModel.scannedAt}`)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            if (this.viewModel.state !== SecurityOverviewState.NoRisk) {
              this.allRisksRow()
            }
          }
          .width('100%')
          .constraintSize({ maxWidth: $r('app.float.content_max_width') })
          .padding({
            top: this.topOffset,
            left: $r('app.float.ds_gutter'),
            right: $r('app.float.ds_gutter'),
            bottom: this.bottomInset,
          })
        }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width('100%')
    .height('100%')
    .onTouch(() => this.app.recordActivity())
  }
}
