import { FrameCallback, UIContext, UIUtils } from '@kit.ArkUI'
import { image } from '@kit.ImageKit'
import {
  AnimationTokens,
  AUDIT_CATEGORY_ORDER,
  AuditIssueType,
  AuditSeverity,
  VaultGroup,
} from '@ohos/common'
import { HideMode, HdsNavDestination } from '@kit.UIDesignKit'
import { DsButton, DsButtonTone, DsButtonVariant } from '../../components/DsButton'
import { EntryAvatar } from '../../components/EntryAvatar'
import { DsContextMenu, dsMenuOptions } from '../../components/DsContextMenu'
import { DsControlSize } from '../../components/DsControlSize'
import { DsGroupPicker, GroupPickerSource } from '../../components/DsGroupPicker'
import { LEVEL_TRANSITION_OFFSET_RATIO } from '../../components/GroupPickerShared'
import { DsMenuItem } from '../../components/DsMenuItem'
import { DsPageHeader } from '../../components/DsPageHeader'
import { dsNavPageTitleBarOptions } from '../../components/DsPageTitleBar'
import { DsSegmentedSwitch, DsSegmentedSwitchItem } from '../../components/DsSegmentedSwitch'
import { dsSheetOptions } from '../../components/DsSheetOptions'
import { DsTag, DsTagSize } from '../../components/DsTag'
import { TAB_BAR_FLOAT_TOP_INSET_VP } from '../../constants/TabBarMetrics'
import { stageOneVaultStore } from '../../model/StageOneVaultStore'
import { appRouter } from '../../navigation/AppRouter'
import { appSessionState } from '../../state/AppSessionState'
import { SecurityRiskListParam } from '../../navigation/RouteParams'
import { AppViewModel, appViewModel } from '../../viewmodel/AppViewModel'
import { EntrySheetMode, entrySheetViewModel } from '../../viewmodel/EntrySheetViewModel'
import {
  issueTypeLabel,
  securityViewModel,
  SecurityRiskRow,
  SecurityViewModel,
} from '../../viewmodel/SecurityViewModel'
import { createGroupFromPicker } from '../vault/GroupPickerActions'
import { relativeTime, severityLabel, severityTone } from './SecurityPresentation'

const SEVERITY_FILTERS: Array<AuditSeverity | undefined> = [
  undefined,
  AuditSeverity.Critical,
  AuditSeverity.Warning,
  AuditSeverity.Hint,
]

const SEVERITY_ITEMS: DsSegmentedSwitchItem[] = [
  { label: $r('app.string.security_filter_all'), enabled: true },
  { label: severityLabel(AuditSeverity.Critical), enabled: true },
  { label: severityLabel(AuditSeverity.Warning), enabled: true },
  { label: severityLabel(AuditSeverity.Hint), enabled: true },
]

// 筛选行高 = 8 上/下内边距 + 34 分段开关（28 槽高 + 3 壳内边距 × 2）。
// HDS 未显式给高时按默认 56 收起，会比设计稿高 6。
const FILTER_BAR_HEIGHT_VP: number = 50
// 空结果说明文字：13fp 按设计稿 150% 行高取 20。
const EMPTY_BODY_LINE_HEIGHT_VP: number = 20
// 筛选切换时截取旧内容做离场层用的组件 id。
const CONTENT_SNAPSHOT_ID: string = 'securityRiskContent'

// 筛选结果是否相同：逐项比较行 id，避免无变化时白播一次过渡，也不为比较分配字符串。
function sameRows(previous: SecurityRiskRow[], next: SecurityRiskRow[]): boolean {
  return previous.length === next.length
    && previous.every((row: SecurityRiskRow, index: number) => row.id === next[index].id)
}

@ComponentV2
export struct RiskListPage {
  @Local private app: AppViewModel = appViewModel
  @Local private viewModel: SecurityViewModel = securityViewModel
  @Local private severityIndex: number = 0
  @Local private typeFilter: AuditIssueType | undefined = undefined
  // 选中的分组及其全部后代 uuid；空数组表示不按分组筛选。
  @Local private groupUuids: string[] = []
  // 列表快照：筛选或审计结果变化时整体替换，build 里不再重复全量过滤。
  @Local private rows: SecurityRiskRow[] = []
  @Local private groupPickerVisible: boolean = false
  @Local private groupPickerBackHandler: (() => boolean) | undefined = undefined
  // 筛选切换时内容区整体横移交叉过渡，避免虚拟列表重建露出空白。
  @Local private contentOpacity: number = 1
  @Local private contentOffsetX: number = 0
  // 离场层：旧内容截图，新内容构建完成后与它反向同程横移。
  @Local private outgoingSnapshot: image.PixelMap | undefined = undefined
  @Local private outgoingOffsetX: number = 0
  @Local private outgoingOpacity: number = 0
  private contentWidthVp: number = 0
  // 连续切筛选时只让最后一次生效，过期的回调直接丢弃。
  private filterSwitchToken: number = 0
  private readonly scroller: Scroller = new Scroller()
  private readonly now: number = Date.now()

  aboutToAppear(): void {
    if (securityViewModel.findings.length === 0) {
      securityViewModel.refresh()
    }
    const param: SecurityRiskListParam | undefined = appRouter.topParam() as SecurityRiskListParam | undefined
    if (param !== undefined && param.type.length > 0) {
      this.typeFilter = param.type as AuditIssueType
    }
    this.rows = this.rowsFor(this.severityIndex, this.typeFilter, this.groupUuids)
  }

  aboutToDisappear(): void {
    this.releaseOutgoing()
  }

  @Monitor('app.revision')
  onVaultDataChanged(): void {
    this.viewModel.refresh()
    this.rows = this.rowsFor(this.severityIndex, this.typeFilter, this.groupUuids)
  }

  private rowsFor(severityIndex: number, type: AuditIssueType | undefined,
    groupUuids: string[]): SecurityRiskRow[] {
    return this.viewModel.filteredFindings({
      severity: SEVERITY_FILTERS[severityIndex],
      type: type,
      groupUuids: groupUuids,
    })
  }

  @Computed
  get currentTypeText(): ResourceStr {
    return this.typeFilter === undefined
      ? $r('app.string.security_filter_all_types')
      : issueTypeLabel(this.typeFilter)
  }

  // 用户改筛选：结果有变化才播一次过渡。有空间顺序的变化（严重度）横移，
  // 方向不明变化（类型、分组、清除）交叉溶解；结果相同时只更新筛选状态，不播动画、不闪。
  private switchFilters(severityIndex: number, typeFilter: AuditIssueType | undefined,
    groupUuids: string[], directional: boolean, forward: boolean = true): void {
    const nextRows: SecurityRiskRow[] = this.rowsFor(severityIndex, typeFilter, groupUuids)
    if (sameRows(nextRows, this.rows)) {
      this.severityIndex = severityIndex
      this.typeFilter = typeFilter
      this.groupUuids = groupUuids
      return
    }
    const swap: () => void = (): void => {
      this.severityIndex = severityIndex
      this.typeFilter = typeFilter
      this.groupUuids = groupUuids
      this.rows = nextRows
      if (nextRows.length > 0) {
        this.scroller.scrollTo({ xOffset: 0, yOffset: 0, animation: false })
      }
    }
    this.switchFilterContent(directional, forward, swap)
  }

  // 截图成功走双层过渡；截图失败或上一次过渡未结束时退回单层过渡。
  private switchFilterContent(directional: boolean, forward: boolean, swap: () => void): void {
    const token: number = ++this.filterSwitchToken
    if (this.outgoingSnapshot !== undefined) {
      this.releaseOutgoing()
    }
    if (this.contentOpacity !== 1 || this.contentOffsetX !== 0) {
      this.playSlideTransition(token, directional, forward, swap, undefined)
      return
    }
    this.getUIContext().getComponentSnapshot().get(CONTENT_SNAPSHOT_ID,
      (error: Error, pixelMap: image.PixelMap) => {
        if (token !== this.filterSwitchToken) {
          if (!error && pixelMap !== undefined) {
            pixelMap.release()
          }
          return
        }
        this.playSlideTransition(token, directional, forward, swap, error ? undefined : pixelMap)
      }, { scale: 1, waitUntilRenderFinished: true })
  }

  private releaseOutgoing(): void {
    const snapshot: image.PixelMap | undefined = this.outgoingSnapshot
    this.outgoingSnapshot = undefined
    if (snapshot !== undefined) {
      snapshot.release()
    }
  }

  // 动画结束时只释放本次过渡持有的截图：字段已被新过渡替换时说明旧图已释放，不能重复释放。
  private releaseSnapshot(snapshot: image.PixelMap): void {
    if (this.outgoingSnapshot === snapshot) {
      this.outgoingSnapshot = undefined
      snapshot.release()
    }
  }

  private playSlideTransition(token: number, directional: boolean, forward: boolean, swap: () => void,
    snapshot: image.PixelMap | undefined): void {
    const uiContext: UIContext = this.getUIContext()
    const offset: number = directional ? this.contentWidthVp * LEVEL_TRANSITION_OFFSET_RATIO : 0
    if (snapshot === undefined) {
      uiContext.animateTo({
        duration: AnimationTokens.DURATION_FAST,
        curve: AnimationTokens.EASE_EXIT,
        onFinish: () => {
          if (token !== this.filterSwitchToken) {
            return
          }
          swap()
          // 新层起点必须同步落到渲染树，否则入场动画会从退场终点反向进入。
          UIUtils.applySync(() => {
            this.contentOffsetX = forward ? offset : -offset
            this.contentOpacity = 0
          })
          uiContext.postFrameCallback(new FilterFadeFrameCallback(() => {
            if (token !== this.filterSwitchToken) {
              return
            }
            uiContext.animateTo(AnimationTokens.FEEDBACK_ANIMATION, () => {
              this.contentOffsetX = 0
              this.contentOpacity = 1
            })
          }))
        },
      }, () => {
        this.contentOffsetX = forward ? -offset : offset
        this.contentOpacity = 0
      })
      return
    }
    // 有方向：新旧两层反向横移并交叉淡变；无方向：离场层原地淡出，新内容在背后直接呈现。
    UIUtils.applySync(() => {
      this.outgoingSnapshot = snapshot
      this.outgoingOffsetX = 0
      this.outgoingOpacity = 1
      this.contentOffsetX = directional ? (forward ? offset : -offset) : 0
      this.contentOpacity = directional ? 0 : 1
    })
    swap()
    uiContext.animateTo({
      duration: AnimationTokens.DURATION_FEEDBACK,
      curve: AnimationTokens.EASE_STATE,
      onFinish: () => this.releaseSnapshot(snapshot),
    }, () => {
      this.outgoingOffsetX = directional ? (forward ? -offset : offset) : 0
      this.outgoingOpacity = 0
      this.contentOffsetX = 0
      this.contentOpacity = 1
    })
  }

  private clearFilters(): void {
    this.switchFilters(0, undefined, [], false)
  }

  private selectType(type: AuditIssueType | undefined): void {
    if (this.typeFilter === type) {
      return
    }
    this.switchFilters(this.severityIndex, type, this.groupUuids, false)
  }

  private openEntry(row: SecurityRiskRow): void {
    if (appSessionState.vaultLocked || entrySheetViewModel.visible) {
      return
    }
    entrySheetViewModel.openEntry(row.entryUuid, EntrySheetMode.Preview)
  }

  private pickGroup(groupUuid: string): void {
    this.groupPickerVisible = false
    this.switchFilters(this.severityIndex, this.typeFilter, stageOneVaultStore.subtreeUuids(groupUuid), false)
  }

  @Builder
  private typeMenuHeader() {
    Column({ space: $r('app.float.ds_space_2') }) {
      Text($r('app.string.security_filter_type'))
        .fontSize($r('app.float.ds_font_body'))
        .fontWeight(600)
        .fontColor($r('app.color.ds_text_primary'))
      Text(this.currentTypeText)
        .fontSize($r('app.float.ds_font_label_sm'))
        .fontColor($r('app.color.ds_text_secondary'))
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({
      top: $r('app.float.ds_space_md'), bottom: $r('app.float.ds_space_md'),
      left: $r('app.float.ds_gutter'), right: $r('app.float.ds_gutter'),
    })
    .backgroundColor($r('app.color.ds_surface_low'))
  }

  @LocalBuilder
  private typeMenuContent() {
    Column() {
      DsMenuItem({
        label: $r('app.string.security_filter_all_types'),
        onAction: () => this.selectType(undefined),
      })
      ForEach(AUDIT_CATEGORY_ORDER, (type: AuditIssueType) => {
        DsMenuItem({
          label: issueTypeLabel(type),
          onAction: () => this.selectType(type),
        })
      }, (type: AuditIssueType) => type)
    }
    .width('100%')
  }

  @LocalBuilder
  private typeMenu() {
    DsContextMenu({
      header: () => {
        this.typeMenuHeader()
      },
      content: () => {
        this.typeMenuContent()
      },
    })
  }

  @Builder
  private pageHeader() {
    DsPageHeader({
      title: $r('app.string.security_risk_list_title'),
      showBack: true,
      onBack: () => appRouter.pop(),
    })
  }

  @LocalBuilder
  private filterRow() {
    Row({ space: $r('app.float.ds_space_sm') }) {
      DsSegmentedSwitch({
        items: SEVERITY_ITEMS,
        selectedIndex: this.severityIndex,
        transparentBackground: true,
        onSelect: (index: number) => {
          this.switchFilters(index, this.typeFilter, this.groupUuids, true, index > this.severityIndex)
          this.app.recordActivity()
        },
      })
        .layoutWeight(1)

      DsButton({
        variant: DsButtonVariant.Text,
        buttonSize: DsControlSize.Small,
        iconOnly: true,
        leadingIcon: $r('app.string.symbol_label'),
        iconSizeOverride: $r('app.float.ds_icon_sm'),
        iconColorOverride: this.typeFilter !== undefined
          ? $r('app.color.ds_primary') : $r('app.color.ds_text_secondary'),
        accessibilityLabelResource: $r('app.string.security_filter_type'),
        menuBuilder: this.typeMenu,
        menuOptions: dsMenuOptions(Placement.BottomRight),
      })

      DsButton({
        variant: DsButtonVariant.Text,
        buttonSize: DsControlSize.Small,
        iconOnly: true,
        leadingIcon: $r('app.string.symbol_folder'),
        iconSizeOverride: $r('app.float.ds_icon_sm'),
        iconColorOverride: this.groupUuids.length > 0
          ? $r('app.color.ds_primary') : $r('app.color.ds_text_secondary'),
        accessibilityLabelResource: $r('app.string.security_filter_group'),
        onTap: () => this.groupPickerVisible = true,
      })
    }
    .width('100%')
    // 与设计稿一致：筛选行固定 50 高，和标题栏声明的收起高度相等，内容不再溢出。
    .height(FILTER_BAR_HEIGHT_VP)
    .alignItems(VerticalAlign.Center)
    .padding({
      top: $r('app.float.ds_space_sm'), bottom: $r('app.float.ds_space_sm'),
      left: $r('app.float.ds_gutter'), right: $r('app.float.ds_gutter'),
    })
  }

  // Repeat 的模板只整体接收 RepeatItem，节点复用时渲染和事件都跟踪当前条目。
  @LocalBuilder
  private riskRow(item: RepeatItem<SecurityRiskRow>) {
    Row({ space: $r('app.float.ds_space_md') }) {
      // 与条目行同一头像组件：方形、36、ds_surface_high 底、首字规则一致。
      EntryAvatar({
        title: item.item.title,
        square: true,
        avatarSize: 36,
        initialsFontSize: $r('app.float.ds_font_label_sm'),
        initialsFontWeight: 600,
      })

      Column({ space: $r('app.float.ds_space_2') }) {
        Row({ space: $r('app.float.ds_space_sm') }) {
          Text(item.item.title)
            .fontSize($r('app.float.ds_font_title'))
            .fontWeight(600)
            .fontColor($r('app.color.ds_text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          DsTag({
            text: severityLabel(item.item.severity),
            tone: severityTone(item.item.severity),
            tagSize: DsTagSize.Small,
          })
        }
        .width('100%')

        Row({ space: $r('app.float.ds_space_sm') }) {
          Text(item.item.evidence)
            .fontSize($r('app.float.ds_font_body_sm'))
            .fontColor($r('app.color.ds_text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(relativeTime(item.item.lastModifiedAt, this.now))
            .fontSize($r('app.float.ds_font_label_sm'))
            .fontColor($r('app.color.ds_text_tertiary'))
        }
        .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({
      top: $r('app.float.ds_space_md'), bottom: $r('app.float.ds_space_md'),
      left: $r('app.float.ds_gutter'), right: $r('app.float.ds_gutter'),
    })
    .onClick(() => this.openEntry(item.item))
  }

  // 筛选无结果：保留标题栏筛选行，内容区给插画 + 说明 + 清除筛选，与保险库的空筛选态同一读法。
  @LocalBuilder
  private emptyResult() {
    Column({ space: $r('app.float.ds_space_16') }) {
      Image($r('app.media.security_empty_search'))
        .draggable(false)
        .width($r('app.float.ds_empty_illustration_width'))
        .aspectRatio(799 / 729)
        .objectFit(ImageFit.Contain)
      Text($r('app.string.security_no_matching_risks'))
        .fontSize($r('app.float.ds_font_headline_md'))
        .fontWeight(600)
        .fontColor($r('app.color.ds_text_primary'))
        .textAlign(TextAlign.Center)
      Text($r('app.string.security_clear_filters_body'))
        .width('80%')
        .fontSize($r('app.float.ds_font_body'))
        .lineHeight(EMPTY_BODY_LINE_HEIGHT_VP)
        .fontColor($r('app.color.ds_text_secondary'))
        .textAlign(TextAlign.Center)
      DsButton({
        label: $r('app.string.security_clear_filters'),
        tone: DsButtonTone.Default,
        onTap: () => this.clearFilters(),
      })
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .padding({
      top: $r('app.float.ds_space_16'), bottom: $r('app.float.ds_space_16'),
      left: $r('app.float.ds_space_24'), right: $r('app.float.ds_space_24'),
    })
  }

  @LocalBuilder
  private groupPickerSheet() {
    DsGroupPicker({
      groupSource: (): GroupPickerSource => {
        const allGroups: VaultGroup[] = this.app.groups()
        return {
          rootGroup: allGroups[0],
          topLevelGroups: this.app.topLevelGroups(),
          allGroups,
        }
      },
      initialGroupUuid: this.groupUuids.length > 0 ? this.groupUuids[0] : '',
      busy: this.app.busy,
      onPicked: (groupUuid: string) => this.pickGroup(groupUuid),
      onClose: () => this.groupPickerVisible = false,
      onCreateGroup: (parentUuid: string, name: string) =>
      createGroupFromPicker(this.getUIContext(), this.app, parentUuid, name),
      onActivity: () => this.app.recordActivity(),
      onBackHandler: (handler: () => boolean) => this.groupPickerBackHandler = handler,
    })
  }

  build() {
    HdsNavDestination() {
      Stack({ alignContent: Alignment.Bottom }) {
        Stack() {
          Column() {
            if (this.rows.length === 0) {
              this.emptyResult()
            } else {
              // List 与保险库首页一致：虚拟列表按需挂载可见行，条目再多也不在首帧全量构建。
              List({ scroller: this.scroller }) {
                Repeat<SecurityRiskRow>(this.rows)
                  .each((item: RepeatItem<SecurityRiskRow>) => {
                    ListItem() {
                      this.riskRow(item)
                    }
                  })
                  .key((row: SecurityRiskRow) => row.id)
                  .virtualScroll({
                    totalCount: this.rows.length,
                    memoryOptimizationStrategy: RepeatMemOptStrategy.ENABLE_AUTO_CACHE_OPTIMIZATION,
                  })
              }
              .width('100%')
              .layoutWeight(1)
              .constraintSize({ maxWidth: $r('app.float.content_max_width') })
              .scrollBar(BarState.Off)
              .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true, effectEdge: EffectEdge.START | EffectEdge.END })
              .cachedCount(6)
              // 允许内容穿入标题栏下方，由标题栏材质模糊覆盖。
              .clip(false)
              .contentEndOffset(TAB_BAR_FLOAT_TOP_INSET_VP)
              .onTouch(() => this.app.recordActivity())
            }
          }
          .width('100%')
          .height('100%')
          .id(CONTENT_SNAPSHOT_ID)
          .opacity(this.contentOpacity)
          .translate({ x: this.contentOffsetX })

          if (this.outgoingSnapshot !== undefined) {
            Image(this.outgoingSnapshot)
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Fill)
              .translate({ x: this.outgoingOffsetX })
              .opacity(this.outgoingOpacity)
              .hitTestBehavior(HitTestMode.None)
          }
        }
        .width('100%')
        .height('100%')
        .clip(true)
        .onAreaChange((_oldValue: Area, newValue: Area) => {
          this.contentWidthVp = Number(newValue.width)
        })

        Stack()
          .width(0)
          .height(0)
          .bindSheet($$this.groupPickerVisible, this.groupPickerSheet(), dsSheetOptions({
            detents: [SheetSize.MEDIUM, SheetSize.LARGE],
            scrollSizeMode: ScrollSizeMode.CONTINUOUS,
            dragBar: false,
            onDisappear: () => this.groupPickerVisible = false,
          }))
      }
      .width('100%')
      .height('100%')
      // 内容横移超出页面的部分在容器层裁掉。
      .clip(true)
    }
    .titleBar(dsNavPageTitleBarOptions(
      (): void => this.pageHeader(),
      (): void => this.filterRow(),
      FILTER_BAR_HEIGHT_VP))
    .bindToScrollable([this.scroller])
    // 与保险库首页一致：标题行常驻，筛选栏随滑动收起，回顶时展开。
    .dynamicHideTitleBar({
      hideTitleArea: false,
      hideBottomBuilder: true,
      hideStatusBar: false,
      mode: HideMode.SCROLL_UP,
    })
    .hideBackButton(true)
    .backgroundColor($r('app.color.ds_surface_canvas'))
  }
}

// 下一帧回调：新列表布局完成后再淡入，条目入场动画不会叠在容器动画上。
class FilterFadeFrameCallback extends FrameCallback {
  private readonly action: () => void

  constructor(action: () => void) {
    super()
    this.action = action
  }

  onFrame(_frameTimeInNano: number): void {
    this.action()
  }
}

@Builder
export function riskListPageBuilder() {
  RiskListPage()
}
