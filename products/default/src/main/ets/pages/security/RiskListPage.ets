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
import { DsButton, DsButtonTone } from '../../components/DsButton'
import { DsContextMenu } from '../../components/DsContextMenu'
import { DsFilterIconButton } from '../../components/DsFilterIconButton'
import { DsGroupPicker, GroupPickerSource } from '../../components/DsGroupPicker'
import { LEVEL_TRANSITION_OFFSET_RATIO } from '../../components/GroupPickerShared'
import { DsMenuItem } from '../../components/DsMenuItem'
import { DsPageHeader } from '../../components/DsPageHeader'
import { dsNavPageTitleBarOptions } from '../../components/DsPageTitleBar'
import { DsRiskRow } from '../../components/DsRiskRow'
import { DsSegmentedSwitch, DsSegmentedSwitchItem } from '../../components/DsSegmentedSwitch'
import { dsResizableSheetOptions } from '../../components/DsSheetOptions'
import { TAB_BAR_FLOAT_TOP_INSET_VP } from '../../constants/TabBarMetrics'
import { ROUTE_SECURITY_RISK_DETAIL } from '../../constants/RouteConstants'
import { stageOneVaultStore } from '../../model/StageOneVaultStore'
import { appRouter } from '../../navigation/AppRouter'
import { SecurityRiskDetailParam, SecurityRiskListParam } from '../../navigation/RouteParams'
import { AppViewModel, appViewModel } from '../../viewmodel/AppViewModel'
import {
  issueTypeLabel,
  RiskSortField,
  securityViewModel,
  SecurityRiskRow,
  SecurityViewModel,
} from '../../viewmodel/SecurityViewModel'
import { createGroupFromPicker } from '../vault/GroupPickerActions'
import { relativeTime, severityLabel, severityRowTone } from './SecurityPresentation'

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
  // 排序方式：默认严重度优先，切筛选不改排序，「清除筛选」恢复默认。
  @Local private sortField: RiskSortField = RiskSortField.Severity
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
    securityViewModel.refreshIfStale(this.app.revision)
    const param: SecurityRiskListParam | undefined = appRouter.topParam() as SecurityRiskListParam | undefined
    if (param !== undefined && param.type.length > 0) {
      this.typeFilter = param.type as AuditIssueType
    }
    this.rows = this.rowsFor(this.severityIndex, this.typeFilter, this.groupUuids, this.sortField)
  }

  aboutToDisappear(): void {
    this.releaseOutgoing()
  }

  @Monitor('app.revision')
  onVaultDataChanged(): void {
    this.viewModel.refreshIfStale(this.app.revision)
    this.rows = this.rowsFor(this.severityIndex, this.typeFilter, this.groupUuids, this.sortField)
  }

  private rowsFor(severityIndex: number, type: AuditIssueType | undefined,
    groupUuids: string[], sortField: RiskSortField): SecurityRiskRow[] {
    return this.viewModel.filteredFindings({
      severity: SEVERITY_FILTERS[severityIndex],
      type: type,
      groupUuids: groupUuids,
    }, sortField)
  }

  // 标题随类型筛选变化：未筛选为「全部风险」，否则为当前类型名。
  @Computed
  get currentTitle(): ResourceStr {
    return this.typeFilter === undefined
      ? $r('app.string.security_risk_list_title')
      : issueTypeLabel(this.typeFilter)
  }

  // 用户改筛选：结果有变化才播一次过渡。有空间顺序的变化（严重度）横移，
  // 方向不明变化（类型、分组、清除）交叉溶解；结果相同时只更新筛选状态，不播动画、不闪。
  private switchFilters(severityIndex: number, typeFilter: AuditIssueType | undefined,
    groupUuids: string[], sortField: RiskSortField, directional: boolean, forward: boolean = true): void {
    const nextRows: SecurityRiskRow[] = this.rowsFor(severityIndex, typeFilter, groupUuids, sortField)
    if (sameRows(nextRows, this.rows)) {
      this.severityIndex = severityIndex
      this.typeFilter = typeFilter
      this.groupUuids = groupUuids
      this.sortField = sortField
      return
    }
    const swap: () => void = (): void => {
      this.severityIndex = severityIndex
      this.typeFilter = typeFilter
      this.groupUuids = groupUuids
      this.sortField = sortField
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
    // 清除筛选同时把排序恢复默认，与保险库首页的重置口径一致。
    this.switchFilters(0, undefined, [], RiskSortField.Severity, false)
  }

  private selectType(type: AuditIssueType | undefined): void {
    if (this.typeFilter === type) {
      return
    }
    this.switchFilters(this.severityIndex, type, this.groupUuids, this.sortField, false)
  }

  // 排序与筛选共用同一段内容过渡：方向不明，交叉溶解；结果顺序不变时只更新状态。
  private selectSort(field: RiskSortField): void {
    if (this.sortField === field) {
      return
    }
    this.switchFilters(this.severityIndex, this.typeFilter, this.groupUuids, field, false)
  }

  // 列表行进入条目的风险详情；详情内的摘要卡再进入条目预览。
  private openRiskDetail(row: SecurityRiskRow): void {
    const param: SecurityRiskDetailParam = { entryUuid: row.entryUuid }
    appRouter.push(ROUTE_SECURITY_RISK_DETAIL, param)
  }

  private pickGroup(groupUuid: string): void {
    this.groupPickerVisible = false
    this.switchFilters(this.severityIndex, this.typeFilter, stageOneVaultStore.subtreeUuids(groupUuid),
      this.sortField, false)
  }

  // 与保险库首页一致：返回键、边缘返回手势先交给选择器退回上一层，其余原因按默认关闭。
  private onGroupPickerWillDismiss(action: DismissSheetAction): void {
    const backHandler: (() => boolean) | undefined = this.groupPickerBackHandler
    if (action.reason === DismissReason.PRESS_BACK && backHandler !== undefined && backHandler()) {
      return
    }
    action.dismiss()
  }

  // 类型菜单与排序菜单共用同一套标题与勾选行。
  @Builder
  private menuHeader(title: Resource, subtitle: Resource) {
    Column({ space: $r('app.float.ds_space_2') }) {
      Text(title)
        .fontSize($r('app.float.ds_font_body'))
        .fontWeight(600)
        .fontColor($r('app.color.ds_text_primary'))
      Text(subtitle)
        .fontSize($r('app.float.ds_font_label_sm'))
        .fontColor($r('app.color.ds_text_level_secondary'))
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({
      top: $r('app.float.ds_space_md'), bottom: $r('app.float.ds_space_md'),
      left: $r('app.float.ds_gutter'), right: $r('app.float.ds_gutter'),
    })
    .backgroundColor($r('app.color.ds_surface_low'))
  }

  // 与保险库首页菜单一致：当前项在行末显示 primary 勾选，其余行留空。
  @LocalBuilder
  private menuChoiceRow(label: Resource, selected: boolean) {
    Row() {
      Text(label)
        .fontSize($r('app.float.ds_font_body'))
        .fontColor($r('app.color.ds_text_primary'))
        .maxLines(1)

      Blank()

      if (selected) {
        SymbolGlyph($r('app.string.symbol_check'))
          .fontSize($r('app.float.ds_icon_sm'))
          .fontColor([$r('app.color.ds_primary')])
          .foregroundColor($r('app.color.ds_primary'))
      }
    }
    .width('100%')
    .height('100%')
    .padding({
      left: $r('app.float.ds_space_16'),
      right: $r('app.float.ds_space_16'),
    })
    .alignItems(VerticalAlign.Center)
  }

  @LocalBuilder
  private typeMenuContent() {
    Column() {
      DsMenuItem({
        customRow: () => {
          this.menuChoiceRow($r('app.string.security_filter_all_types'), this.typeFilter === undefined)
        },
        onAction: () => this.selectType(undefined),
      })
      ForEach(AUDIT_CATEGORY_ORDER, (type: AuditIssueType) => {
        DsMenuItem({
          customRow: () => {
            this.menuChoiceRow(issueTypeLabel(type), this.typeFilter === type)
          },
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
        this.menuHeader($r('app.string.security_filter_type'),
          $r('app.string.security_filter_type_hint'))
      },
      content: () => {
        this.typeMenuContent()
      },
    })
  }

  @LocalBuilder
  private sortMenuContent() {
    Column() {
      DsMenuItem({
        customRow: () => {
          this.menuChoiceRow($r('app.string.security_sort_severity'),
            this.sortField === RiskSortField.Severity)
        },
        onAction: () => this.selectSort(RiskSortField.Severity),
      })
      DsMenuItem({
        customRow: () => {
          this.menuChoiceRow($r('app.string.sort_by_modified'), this.sortField === RiskSortField.LastModified)
        },
        onAction: () => this.selectSort(RiskSortField.LastModified),
      })
      DsMenuItem({
        customRow: () => {
          this.menuChoiceRow($r('app.string.sort_by_title'), this.sortField === RiskSortField.Title)
        },
        onAction: () => this.selectSort(RiskSortField.Title),
      })
    }
    .width('100%')
  }

  @LocalBuilder
  private sortMenu() {
    DsContextMenu({
      header: () => {
        this.menuHeader($r('app.string.sort_menu_title'),
          $r('app.string.security_sort_menu_subtitle'))
      },
      content: () => {
        this.sortMenuContent()
      },
    })
  }

  @Builder
  private pageHeader() {
    DsPageHeader({
      title: this.currentTitle,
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
          this.switchFilters(index, this.typeFilter, this.groupUuids, this.sortField, true,
            index > this.severityIndex)
          this.app.recordActivity()
        },
      })
        .layoutWeight(1)

      // 三个筛选图标统一：图标保持次级色，偏离默认时只在右上角加圆点角标。
      DsFilterIconButton({
        icon: $r('app.string.symbol_label'),
        accessibilityLabel: $r('app.string.security_filter_type'),
        active: this.typeFilter !== undefined,
        menuBuilder: this.typeMenu,
      })

      DsFilterIconButton({
        icon: $r('app.string.symbol_folder'),
        accessibilityLabel: $r('app.string.security_filter_group'),
        active: this.groupUuids.length > 0,
        onTap: () => this.groupPickerVisible = true,
      })

      DsFilterIconButton({
        icon: $r('app.string.symbol_sort'),
        accessibilityLabel: $r('app.string.filter_sort_a11y'),
        active: this.sortField !== RiskSortField.Severity,
        menuBuilder: this.sortMenu,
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
    DsRiskRow({
      title: item.item.title,
      evidence: item.item.evidence,
      moreCount: item.item.moreCount,
      timeText: relativeTime(item.item.lastModifiedAt, this.now),
      severityText: severityLabel(item.item.severity),
      tone: severityRowTone(item.item.severity),
      entryUuid: item.item.entryUuid,
      hasAvatar: item.item.hasAvatar,
      avatarVersion: this.app.revision,
      onRowClick: () => this.openRiskDetail(item.item),
    })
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
        .fontColor($r('app.color.ds_text_level_secondary'))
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
          // 与保险库首页同参数：半屏打开、可上拖展开，返回键先退选择器层级。
          .bindSheet($$this.groupPickerVisible, this.groupPickerSheet(), dsResizableSheetOptions({
            onWillDismiss: (action: DismissSheetAction) => this.onGroupPickerWillDismiss(action),
            onDisappear: () => {
              this.groupPickerVisible = false
              this.groupPickerBackHandler = undefined
            },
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
