import { BusinessError } from '@kit.BasicServicesKit'
import { FrameCallback, promptAction, UIContext, UIUtils } from '@kit.ArkUI'
import { image } from '@kit.ImageKit'
import { AnimationTokens, ItemTemplate, measureVp } from '@ohos/common'
import {
  hdsMaterial,
  HideMode,
  HdsNavigation,
  HdsNavigationTitleBarOptions,
  HdsNavigationTitleMode,
  ScrollEffectType,
} from '@kit.UIDesignKit'
import { LogUtil } from '@pura/harmony-utils'
import { DsBottomActionBar } from '../../components/DsBottomActionBar'
import { DsButton, DsButtonTone, DsButtonVariant } from '../../components/DsButton'
import { DeferredAction } from '../../components/DeferredAction'
import { DsContextMenu, dsContextMenuOptions } from '../../components/DsContextMenu'
import { DsListRowMotion } from '../../components/DsListRowMotion'
import { dsDialogOptions } from '../../components/DsDialog'
import { DsMenuGroup } from '../../components/DsMenuGroup'
import { DsMenuItem, DsMenuItemTheme } from '../../components/DsMenuItem'
import { dsContentSheetHeight, dsSheetOptions } from '../../components/DsSheetOptions'
import { DsNotice, DsNoticeTone } from '../../components/DsNotice'
import { PASSWORD_FONT_FAMILY } from '../../constants/FontConstants'
import { TAB_BAR_FLOAT_TOP_INSET_VP } from '../../constants/TabBarMetrics'
import {
  VAULT_FILTER_BAR_HEIGHT_VP,
  VAULT_TITLE_BAR_MASK_EXTRA_HEIGHT_VP,
} from '../../constants/VaultHeaderMetrics'
import { appSessionState, AppSessionState } from '../../state/AppSessionState'
import { AppViewModel, appViewModel } from '../../viewmodel/AppViewModel'
import { ENTRY_FIELD_PASSWORD, ENTRY_FIELD_USERNAME } from '../../viewmodel/EntryPresentation'
import { EntryGroupHeaderModel, EntryListItem, EntryListItemKind, EntryRowModel } from '../../viewmodel/EntryRowModel'
import { HomeEntryListViewModel, homeEntryListViewModel } from '../../viewmodel/HomeEntryListViewModel'
import {
  FilterTransition,
  HomeSnapshotCause,
  VaultHomeViewModel,
  vaultHomeViewModel,
} from '../../viewmodel/VaultHomeViewModel'
import { EntrySheetMode, entrySheetViewModel } from '../../viewmodel/EntrySheetViewModel'
import { copyEntryValue } from './EntryClipboardActions'
import { EntryDeleteDialog } from './EntryDeleteDialog'
import { EntryTemplatePicker } from './EntryTemplatePicker'
import { VaultEntryRow } from './VaultEntryRow'
import { animateBatchTransition, vaultTabChrome } from './VaultTabChrome'
import { LEVEL_TRANSITION_OFFSET_RATIO } from '../../components/GroupPickerShared'
import { DsControlSize } from '../../components/DsControlSize'
import { DsToastHost } from '../../components/DsToast'

// 筛选切换离场截图的组件标识。
const CONTENT_SNAPSHOT_ID: string = 'vaultHomeContent'
// 模板选择在 390 宽两列时的内容高，只作首帧估位，实测值到达后覆盖。
const TEMPLATE_PICKER_CONTENT_HEIGHT_VP: number = 490

@ComponentV2
export struct VaultHomePage {
  private readonly scroller: ListScroller = new ListScroller()
  @Local private session: AppSessionState = appSessionState
  @Local private home: VaultHomeViewModel = vaultHomeViewModel
  @Local private list: HomeEntryListViewModel = homeEntryListViewModel
  @Local private app: AppViewModel = appViewModel
  @Local private templatePickerVisible: boolean = false
  // 模板卡列数随宽度变化，面板高度取内容实测值；390 宽两列时约 490。
  @Local private templatePickerContentHeight: number = TEMPLATE_PICKER_CONTENT_HEIGHT_VP
  // 空白条目不算「选择模板」，不写入最近使用。
  @Local private pickedSkipRecent: boolean = false
  // 新建条目保存后待定位的行 uuid：只被 @Monitor 读一次，不参与渲染。
  private pendingRevealEntryUuid: string = ''
  @Local private fabHasAppeared: boolean = false
  @Local private batchBarHeight: number = 0
  // 筛选切换时内容区整体横移交叉，避免列表硬切与空白割裂。
  @Local private contentOpacity: number = 1
  @Local private contentOffsetX: number = 0
  // 离场层用切换前的内容截图，新旧两层同程交叉，虚拟列表重建不会露出空白。
  @Local private outgoingSnapshot: image.PixelMap | undefined = undefined
  @Local private outgoingOffsetX: number = 0
  @Local private outgoingOpacity: number = 0
  private contentWidthVp: number = 0
  // 连续切筛选只让最后一次生效，过期的回调直接丢弃。
  private filterSwitchToken: number = 0
  private removalToken: number = 0
  // 离场动画开始时在视口内的行：只有它们需要逐行收缩，其余离场行直接占零高度，避免整表逐行挂载。
  private visibleStart: number = 0
  private visibleEnd: number = 0
  private removalVisibleKeys: Set<string> = new Set()
  private removalLeavingKeys: Set<string> = new Set()
  private readonly deleteDialogController: promptAction.DialogController = new promptAction.DialogController()
  private pendingDeleteRow: EntryRowModel | undefined = undefined
  private readonly deferredMenuAction: DeferredAction = new DeferredAction()
  private pickedTemplate: ItemTemplate | undefined = undefined
  private pickedGroupUuid: string = ''
  private readonly stateSwitchTransition: TransitionEffect = TransitionEffect.OPACITY
    .animation(AnimationTokens.FEEDBACK_ANIMATION)

  aboutToAppear(): void {
    this.home.showChrome()
    this.list.subscribeHoldingHand()
    this.list.refresh()
    this.restoreScroll()
  }

  aboutToDisappear(): void {
    this.list.unsubscribeHoldingHand()
    this.captureScrollOffset()
    this.releaseOutgoing()
  }

  // 安全中心空态请求新建：切到本模块后直接打开模板选择。
  @Monitor('app.pendingNewEntry')
  onNewEntryRequested(): void {
    if (this.app.consumeNewEntryRequest()) {
      this.templatePickerVisible = true
    }
  }

  // 全局 EntrySheet 保存新条目后，定位到该条目；写入发生在列表快照重建之前。
  @Monitor('app.lastCreatedEntryUuid')
  onEntryCreated(): void {
    const entryUuid: string = this.app.consumeCreatedEntry()
    if (entryUuid.length > 0) {
      this.pendingRevealEntryUuid = entryUuid
    }
  }

  // entries 是 rebuild 结束时整体替换的快照数组，监听它即监听重建完成。
  @Monitor('home.entries')
  onEntriesChanged(): void {
    if (this.session.vaultLocked) {
      this.pendingRevealEntryUuid = ''
      this.list.refresh()
      return
    }
    const revealEntryUuid: string = this.pendingRevealEntryUuid
    this.pendingRevealEntryUuid = ''
    // 筛选切换是新数据集：与风险列表同一条过渡，先淡出旧内容，再回顶刷新，最后淡入。
    if (this.home.snapshotCause === HomeSnapshotCause.Filter) {
      if (!this.home.isSearching && this.sameVisibleRows()) {
        this.list.refresh()
        return
      }
      this.home.scrollOffset = 0
      this.switchFilterContent(() => {
        if (this.list.items.length > 0) {
          this.scroller.scrollTo({ xOffset: 0, yOffset: 0, animation: false })
        }
        this.list.refresh()
      })
      return
    }
    // 搜索逐字符刷新：只做整体淡入淡出，不播逐行离场收缩，避免连续输入时反复打断列表布局。
    if (this.home.snapshotCause === HomeSnapshotCause.Search) {
      this.getUIContext().animateTo(AnimationTokens.FEEDBACK_ANIMATION, () => {
        this.list.refresh()
      })
      return
    }
    const leaving: EntryListItem[] = this.list.leavingItems()
    if (leaving.length > 0) {
      this.animateRemoval(leaving)
      return
    }
    this.getUIContext().animateTo(AnimationTokens.FEEDBACK_ANIMATION, () => {
      this.list.refresh()
    })
    if (revealEntryUuid.length > 0) {
      this.revealEntry(revealEntryUuid)
      return
    }
    this.restoreScroll()
  }

  // 筛选切换：截取旧内容做离场层，新内容在下方反向进入，两层同程 300ms 交叉横移。
  // 虚拟列表重建发生在离场层背后，交接时不会露出空白；截图不可用时退回单层过渡。
  private switchFilterContent(swap: () => void): void {
    const token: number = ++this.filterSwitchToken
    if (this.outgoingSnapshot !== undefined) {
      this.releaseOutgoing()
    }
    if (this.contentOpacity !== 1 || this.contentOffsetX !== 0) {
      this.playSlideTransition(token, swap, undefined)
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
        this.playSlideTransition(token, swap, error ? undefined : pixelMap)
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

  private playSlideTransition(token: number, swap: () => void,
    snapshot: image.PixelMap | undefined): void {
    const uiContext: UIContext = this.getUIContext()
    // 只有带空间顺序的变化（三模式页签）横移；分组、标签、排序、清除方向不明，走原地交叉溶解。
    const transition: FilterTransition = this.home.filterTransition
    const directional: boolean = transition !== FilterTransition.CrossFade
    const forward: boolean = transition === FilterTransition.Forward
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
          uiContext.postFrameCallback(new HomeScrollFrameCallback(() => {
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

  // 新快照的条目顺序：与当前可见行逐一比对，一致时说明筛选结果没变，不播过渡。
  // 逐项比较避免每次筛选都拼两条大字符串。
  private sameVisibleRows(): boolean {
    let index: number = 0
    for (const item of this.list.items) {
      if (item.kind !== EntryListItemKind.Row || item.row === undefined) {
        continue
      }
      if (index >= this.home.entries.length || item.row.uuid !== this.home.entries[index].uuid) {
        return false
      }
      index++
    }
    return index === this.home.entries.length
  }

  private captureScrollOffset(): void {
    this.home.scrollOffset = this.scroller.currentOffset().yOffset
  }

  // 列表重建后要等下一帧布局完成再定位，否则滚动命令会落在旧内容上。
  private postNextFrame(action: () => void): void {
    this.getUIContext().postFrameCallback(new HomeScrollFrameCallback(action))
  }

  private restoreScroll(): void {
    const offset: number = this.home.scrollOffset
    if (offset <= 0) {
      return
    }
    this.postNextFrame(() => {
      // List 已保留同一偏移时跳过，避免每次数据重建都触发一次原生滚动。
      if (Math.abs(this.scroller.currentOffset().yOffset - offset) > 1) {
        this.scroller.scrollTo({ xOffset: 0, yOffset: offset, animation: false })
      }
    })
  }

  // 新条目不在当前筛选结果里时下标为 -1，保持用户筛选不动。
  // 用偏移而不是 scrollToIndex：Repeat.virtualScroll 按索引跳转会按估算高度定位，留下未渲染的空白。
  private revealEntry(entryUuid: string): void {
    const index: number = this.list.indexOfEntry(entryUuid)
    if (index < 0) {
      return
    }
    const items: EntryListItem[] = this.list.items
    const rowHeight: number = measureVp(this.getUIContext(), $r('app.float.ds_entry_row_height'))
    const headerHeight: number = measureVp(this.getUIContext(), $r('app.float.ds_tab_height_sm'))
    let offset: number = 0
    for (let i: number = 0; i < index; i++) {
      offset += items[i].kind === EntryListItemKind.Row ? rowHeight : headerHeight
    }
    this.home.scrollOffset = offset
    this.postNextFrame(() => {
      this.scroller.scrollTo({ xOffset: 0, yOffset: offset, animation: false })
    })
  }

  // 行与分组头先收缩高度并淡出，下方内容随收缩上移，动画结束再刷新移除节点。
  private animateRemoval(leaving: EntryListItem[]): void {
    const token: number = ++this.removalToken
    this.removalLeavingKeys = new Set(leaving.map((item: EntryListItem) => item.key))
    const visible: EntryListItem[] = this.list.items.slice(this.visibleStart, this.visibleEnd + 1)
    this.removalVisibleKeys = new Set(visible.map((item: EntryListItem) => item.key))
    // 只有视口内的离场行需要真的收缩，其余行由占位分支挡住，避免整表写行状态。
    const collapsing: EntryListItem[] = visible.filter((item: EntryListItem) =>
    this.removalLeavingKeys.has(item.key))
    this.getUIContext().animateTo({
      duration: AnimationTokens.STATE_TRANSITION_DURATION,
      curve: AnimationTokens.EASE_EXIT,
      onFinish: () => {
        if (token !== this.removalToken) {
          return
        }
        this.list.refresh()
        this.removalLeavingKeys.clear()
        this.removalVisibleKeys.clear()
      },
    }, () => {
      for (const item of collapsing) {
        const model: EntryRowModel | EntryGroupHeaderModel = item.row ?? item.header!
        model.leaving = true
      }
    })
  }

  @Monitor('app.status')
  onStatusChanged(): void {
    if (this.app.status.length > 0) {
      DsToastHost.show(this.getUIContext(), this.app.status)
    }
  }

  @Computed
  get bottomGap(): number {
    return measureVp(this.getUIContext(), $r('app.float.ds_space_sm'))
  }

  @Computed
  get bottomAvoidHeight(): number {
    return TAB_BAR_FLOAT_TOP_INSET_VP + this.bottomGap
  }

  @Computed
  get templatePickerDetent(): number {
    return dsContentSheetHeight(this.getUIContext(), this.templatePickerContentHeight)
  }

  @Computed
  get contentBottomAvoid(): number {
    return this.home.batchMode ? this.batchBarHeight + this.bottomGap : this.bottomAvoidHeight
  }

  @Computed
  get readOnly(): boolean {
    return this.app.readOnly
  }

  @Computed
  get showNewEntryFab(): boolean {
    return this.home.hasAnyEntry && !this.readOnly && !this.home.batchMode
  }

  @Computed
  get readonlyBody(): ResourceStr {
    return this.app.isKdbx31()
      ? $r('app.string.vault_readonly_kdbx31')
      : $r('app.string.vault_readonly_permission')
  }

  @Computed
  get batchArchiveLabel(): ResourceStr {
    return this.home.isArchivedMode
      ? $r('app.string.entry_batch_restore')
      : $r('app.string.entry_batch_archive')
  }

  private openTemplatePicker(groupUuid: string): void {
    this.pickedGroupUuid = groupUuid
    this.pickedTemplate = undefined
    this.pickedSkipRecent = false
    this.templatePickerVisible = true
  }

  // 选择器完全收起后才打开编辑半模态，顺序固定，不并发两个半模态。
  private onTemplatePickerDisappeared(): void {
    const template: ItemTemplate | undefined = this.pickedTemplate
    if (template === undefined) {
      return
    }
    const groupUuid: string = this.pickedGroupUuid
    const skipRecent: boolean = this.pickedSkipRecent
    this.pickedTemplate = undefined
    this.pickedGroupUuid = ''
    this.pickedSkipRecent = false
    if (!skipRecent) {
      this.app.markTemplateUsed(template)
    }
    entrySheetViewModel.openNew(template, groupUuid)
  }

  private onRowTap(row: EntryRowModel): void {
    if (this.home.batchMode) {
      this.home.toggleSelection(row.uuid)
      return
    }
    this.openEntry(row, EntrySheetMode.Preview)
  }

  private openEntry(row: EntryRowModel, mode: EntrySheetMode): void {
    if (this.session.vaultLocked || entrySheetViewModel.visible) {
      return
    }
    entrySheetViewModel.openEntry(row.uuid, mode)
  }

  // 菜单含预览图时在子窗显示，层级高于主窗弹窗与半模态；菜单项动作须等菜单彻底消失再执行，否则会被预览图盖住。
  private onRowMenuClosed(): void {
    this.deferredMenuAction.run()
  }

  private openDeleteDialog(row: EntryRowModel | undefined): void {
    this.pendingDeleteRow = row
    this.getUIContext()
      .getPromptAction()
      .presentCustomDialog(() => this.deleteDialog(), this.deleteDialogController, dsDialogOptions())
      .catch((error: BusinessError) => {
        LogUtil.error(`打开删除确认弹窗失败，错误码=${error.code}，错误信息=${error.message}`)
      })
  }

  private runDelete(): void {
    const row: EntryRowModel | undefined = this.pendingDeleteRow
    if (row === undefined) {
      return
    }
    // 落盘是异步写文件，等回调再关弹窗不会被关掉，必须先关再删。
    this.deleteDialogController.close()
    // 失败提示由 @Monitor('app.status') 统一弹出，这里只处理成功后的列表刷新。
    this.app.deleteEntry(row.uuid).then((deleted: boolean) => {
      if (deleted) {
        this.app.refreshHomeSnapshot()
        DsToastHost.show(this.getUIContext(), $r('app.string.entry_moved_to_recycle_bin'))
      }
    })
  }

  private runBatchDelete(): void {
    const uuids: string[] = this.home.selectedUuids
    this.deleteDialogController.close()
    this.app.deleteEntries(uuids).then((deleted: boolean) => {
      if (deleted) {
        this.app.refreshHomeSnapshot()
        DsToastHost.show(this.getUIContext(), $r('app.string.entry_moved_to_recycle_bin'))
      }
      this.animateExitBatch()
    })
  }

  // 标题栏高度由 HDS 安全区驱动，必须在显式动画闭包里退出，否则筛选区与列表整段跳变。
  private animateExitBatch(): void {
    animateBatchTransition(this.getUIContext(), () => this.home.exitBatch())
  }

  @Builder
  private deleteDialog() {
    EntryDeleteDialog({
      batch: this.pendingDeleteRow === undefined,
      onCancel: () => this.deleteDialogController.close(),
      onConfirm: () => {
        if (this.pendingDeleteRow === undefined) {
          this.runBatchDelete()
        } else {
          this.runDelete()
        }
      },
    })
  }

  private archiveSelection(): void {
    const archived: boolean = !this.home.isArchivedMode
    const uuids: string[] = this.home.selectedUuids
    this.app.setArchivedMany(uuids, archived).then((applied: boolean) => {
      if (applied) {
        this.app.refreshHomeSnapshot()
        DsToastHost.show(this.getUIContext(),
          archived ? $r('app.string.entry_archived') : $r('app.string.entry_restored'))
      }
      this.animateExitBatch()
    })
  }

  // 归档状态由 ViewModel 翻转，成功提示需按调用前的状态判断方向。
  private toggleArchive(row: EntryRowModel): void {
    const archiving: boolean = !row.archived
    this.app.toggleArchived(row.uuid).then((applied: boolean) => {
      if (applied) {
        DsToastHost.show(this.getUIContext(),
          archiving ? $r('app.string.entry_archived') : $r('app.string.entry_restored'))
      }
    })
  }

  private copyField(row: EntryRowModel, fieldName: string): void {
    copyEntryValue(this.getUIContext(), this.app, row.fieldValue(fieldName))
  }

  @Builder
  private readonlyNotice() {
    Row() {
      DsNotice({
        tone: DsNoticeTone.Default,
        title: $r('app.string.vault_readonly_title'),
        body: this.readonlyBody,
      })
    }
    .width('100%')
    .padding({
      left: $r('app.float.ds_gutter'),
      right: $r('app.float.ds_gutter'),
      bottom: $r('app.float.ds_space_sm'),
    })
  }

  @Builder
  private groupHeader(item: RepeatItem<EntryListItem>) {
    DsListRowMotion({
      leaving: item.item.header!.leaving,
    }) {
      this.headerRow(item.item.header!.groupName, item.item.header!.count, true, item.item.header!.groupUuid)
    }
  }

  @Builder
  private sectionHeader(item: RepeatItem<EntryListItem>) {
    DsListRowMotion({
      leaving: item.item.section!.leaving,
    }) {
      this.headerRow(item.item.section!.name, item.item.section!.count, false, '')
    }
  }

  // 分组段头与搜索分区段头共用一行；分区没有 uuid，也不显示「在此新建」。
  @Builder
  private headerRow(name: string, count: number, showAdd: boolean, groupUuid: string) {
    Row({ space: $r('app.float.ds_space_sm') }) {
      Text(name)
        .fontSize($r('app.float.ds_font_label_sm'))
        .fontWeight(600)
        .letterSpacing($r('app.float.ds_tracking_wide_2xl'))
        .fontColor($r('app.color.ds_text_level_tertiary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text(String(count))
        .fontSize($r('app.float.ds_font_label_sm'))
        .fontFamily(PASSWORD_FONT_FAMILY)
        .fontColor($r('app.color.ds_text_level_tertiary'))
      Blank()

      if (!this.readOnly && !this.home.batchMode && showAdd) {
        DsButton({
          variant: DsButtonVariant.Text,
          buttonSize: DsControlSize.Small,
          iconOnly: true,
          leadingIcon: $r('app.string.symbol_add'),
          iconSizeOverride: $r('app.float.ds_icon_sm'),
          iconColorOverride: $r('app.color.ds_text_level_secondary'),
          accessibilityLabelResource: $r('app.string.new_entry'),
          onTap: () => this.openTemplatePicker(groupUuid),
        })
      }
    }
    .width('100%')
    .height($r('app.float.ds_tab_height_sm'))
    .padding({ left: $r('app.float.ds_gutter'), right: $r('app.float.ds_gutter') })
    .alignItems(VerticalAlign.Center)
  }

  private swipeEnd(item: RepeatItem<EntryListItem>): (() => void) | undefined {
    if (this.removalLeavingKeys.has(item.item.key) || this.readOnly || this.home.batchMode) {
      return undefined
    }
    return (): void => this.swipeActions(item)
  }

  @Builder
  private swipeActionButton(icon: Resource, glyphColor: Resource, background: Resource, onTap: () => void) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      SymbolGlyph(icon)
        .fontSize($r('app.float.ds_icon_sm'))
        .fontColor([glyphColor])
        .foregroundColor(glyphColor)
    }
    .width($r('app.float.ds_swipe_action_width'))
    .height('100%')
    .borderRadius($r('app.float.ds_radius_none'))
    .backgroundColor(background)
    .onClick(onTap)
  }

  @Builder
  private swipeActions(item: RepeatItem<EntryListItem>) {
    Row() {
      this.swipeActionButton($r('app.string.symbol_edit'), $r('app.color.ds_on_primary'), $r('app.color.ds_primary'),
        () => {
          this.openEntry(item.item.row!, EntrySheetMode.Edit)
          this.scroller.closeAllSwipeActions()
        })
      this.swipeActionButton(
        item.item.row!.archived ? $r('app.string.symbol_unarchive') : $r('app.string.symbol_archive'),
        $r('app.color.ds_text_primary'), $r('app.color.ds_surface_high'), () => this.toggleArchive(item.item.row!))
      this.swipeActionButton($r('app.string.symbol_delete'), $r('app.color.ds_on_primary'), $r('app.color.ds_error'),
        () => this.openDeleteDialog(item.item.row!))
    }
    .height('100%')
  }

  @Builder
  private menuTemplateTag(row: EntryRowModel) {
    Row({ space: $r('app.float.ds_space_xs') }) {
      SymbolGlyph($r('app.string.symbol_description'))
        .fontSize($r('app.float.ds_icon_tiny'))
        .fontColor([$r('app.color.ds_text_level_secondary')])
        .foregroundColor($r('app.color.ds_text_level_secondary'))
      Text(row.menuTemplateLabel())
        .fontSize($r('app.float.ds_font_label_md'))
        .fontWeight(600)
        .letterSpacing($r('app.float.ds_tracking_wide_md'))
        .fontColor($r('app.color.ds_text_primary'))
        .maxLines(1)
    }
    .height($r('app.float.ds_context_menu_tag_height'))
    .padding({ left: $r('app.float.ds_space_xs'), right: $r('app.float.ds_space_sm') })
    .backgroundColor($r('app.color.ds_surface_high'))
    .alignItems(VerticalAlign.Center)
  }

  @LocalBuilder
  private menuHeader(row: EntryRowModel) {
    Column({ space: $r('app.float.ds_space_6') }) {
      Row() {
        Row({ space: $r('app.float.ds_space_xs') }) {
          SymbolGlyph($r('app.string.symbol_folder'))
            .fontSize($r('app.float.ds_icon_xs'))
            .fontColor([$r('app.color.ds_text_level_secondary')])
            .foregroundColor($r('app.color.ds_text_level_secondary'))
          Text(row.menuGroupName)
            .fontSize($r('app.float.ds_font_label_md'))
            .fontWeight(600)
            .fontColor($r('app.color.ds_text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .height($r('app.float.ds_context_menu_tag_height'))
        .alignItems(VerticalAlign.Center)

        this.menuTemplateTag(row)
      }
      .width('100%')
      .height($r('app.float.ds_context_menu_tag_height'))
      .justifyContent(FlexAlign.SpaceBetween)
      .alignItems(VerticalAlign.Center)

      if (row.menuSubtitle().length > 0) {
        Text(row.menuSubtitle())
          .width('100%')
          .fontSize($r('app.float.ds_font_label_sm'))
          .fontColor($r('app.color.ds_text_level_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width('100%')
    .height($r('app.float.ds_context_menu_header_height'))
    .padding({
      left: $r('app.float.ds_gutter'),
      right: $r('app.float.ds_gutter'),
      top: $r('app.float.ds_space_md'),
      bottom: $r('app.float.ds_space_md'),
    })
    .backgroundColor($r('app.color.ds_surface_low'))
    .alignItems(HorizontalAlign.Start)
  }

  @LocalBuilder
  private copyGroup(row: EntryRowModel) {
    DsMenuItem({
      icon: $r('app.string.symbol_person'),
      label: $r('app.string.entry_menu_copy_username'),
      onAction: () => this.copyField(row, ENTRY_FIELD_USERNAME),
    })
    DsMenuItem({
      icon: $r('app.string.symbol_key'),
      label: $r('app.string.entry_menu_copy_password'),
      onAction: () => this.copyField(row, ENTRY_FIELD_PASSWORD),
    })
  }

  @LocalBuilder
  private manageGroup(row: EntryRowModel) {
    DsMenuItem({
      icon: $r('app.string.symbol_edit'),
      label: $r('app.string.entry_menu_edit'),
      onAction: () => {
        this.deferredMenuAction.defer(() => this.openEntry(row, EntrySheetMode.Edit))
      },
    })
    DsMenuItem({
      icon: row.archived ? $r('app.string.symbol_unarchive') : $r('app.string.symbol_archive'),
      label: row.archived ? $r('app.string.entry_menu_restore') : $r('app.string.entry_menu_archive'),
      onAction: () => this.toggleArchive(row),
    })
    DsMenuItem({
      icon: $r('app.string.symbol_check_box'),
      label: $r('app.string.entry_menu_select'),
      onAction: () => {
        this.deferredMenuAction.defer(() => animateBatchTransition(this.getUIContext(), () => {
          this.home.enterBatch(row.uuid)
        }))
      },
    })
  }

  @LocalBuilder
  private deleteGroup(row: EntryRowModel) {
    DsMenuItem({
      icon: $r('app.string.symbol_delete'),
      label: $r('app.string.entry_menu_delete'),
      theme: DsMenuItemTheme.Error,
      onAction: () => {
        this.deferredMenuAction.defer(() => this.openDeleteDialog(row))
      },
    })
  }

  @LocalBuilder
  private menuContent(row: EntryRowModel) {
    DsMenuGroup({
      dividerTop: false,
      content: () => {
        this.copyGroup(row)
      },
    })
    if (!this.readOnly) {
      DsMenuGroup({
        dividerTop: true,
        content: () => {
          this.manageGroup(row)
        },
      })
      DsMenuGroup({
        dividerTop: true,
        content: () => {
          this.deleteGroup(row)
        },
      })
    }
  }

  @Builder
  private rowMenu(row: EntryRowModel) {
    DsContextMenu({
      header: () => {
        this.menuHeader(row)
      },
      content: () => {
        this.menuContent(row)
      },
    })
  }

  // Builder 保留完整 RepeatItem，节点复用时渲染和事件都能跟踪当前条目。
  @Builder
  private entryRow(item: RepeatItem<EntryListItem>) {
    // 外层 Column 只承载长按菜单：组件带尾随 Builder 时无法在调用处继续链属性。
    Column() {
      DsListRowMotion({
        leaving: item.item.row!.leaving,
      }) {
        VaultEntryRow({
          item: item,
          favoriteEnabled: !this.readOnly,
          onRowClick: () => this.onRowTap(item.item.row!),
          onFavoriteToggle: (_next: boolean) => this.list.toggleFavorite(item.item.row!.uuid),
        })
      }
    }
    .width('100%')
    .bindContextMenu(this.rowMenu(item.item.row!), ResponseType.LongPress,
      dsContextMenuOptions(() => this.onRowMenuClosed(), Placement.BottomRight))
  }

  // 视口外的离场行只占零高度：收缩会让列表不断把后续行拉进视口，整表逐行构建代价过高。
  @Builder
  private listItemBody(item: RepeatItem<EntryListItem>) {
    if (this.removalLeavingKeys.has(item.item.key) && !this.removalVisibleKeys.has(item.item.key)) {
      Row()
        .width('100%')
        .height(0)
    } else if (item.item.kind === EntryListItemKind.Header) {
      this.groupHeader(item)
    } else if (item.item.kind === EntryListItemKind.Section) {
      this.sectionHeader(item)
    } else {
      this.entryRow(item)
    }
  }

  @Builder
  private listFooter() {
    ListItem() {
      Column()
        .width('100%')
        .height(this.contentBottomAvoid)
    }
  }

  @Builder
  private entryList() {
    List({ scroller: this.scroller }) {
      Repeat<EntryListItem>(this.list.items)
        .each(() => {})
        .key((item: EntryListItem) => item.key)
        .virtualScroll({
          totalCount: this.list.items.length,
          memoryOptimizationStrategy: RepeatMemOptStrategy.ENABLE_AUTO_CACHE_OPTIMIZATION,
        })
        .templateId((item: EntryListItem) => item.kind)
        .template(EntryListItemKind.Header, (item: RepeatItem<EntryListItem>) => {
          ListItem() {
            this.listItemBody(item)
          }
        })
        .template(EntryListItemKind.Section, (item: RepeatItem<EntryListItem>) => {
          ListItem() {
            this.listItemBody(item)
          }
        })
        .template(EntryListItemKind.Row, (item: RepeatItem<EntryListItem>) => {
          ListItem() {
            this.listItemBody(item)
          }
          .swipeAction({
            end: this.swipeEnd(item),
            edgeEffect: SwipeEdgeEffect.None,
          })
        })

      this.listFooter()
    }
    .width('100%')
    .layoutWeight(1)
    .constraintSize({ maxWidth: $r('app.float.content_max_width') })
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true, effectEdge: EffectEdge.START | EffectEdge.END })
    .cachedCount(6)
    .clip(false)
    .onTouch(() => this.app.recordActivity())
    .onScrollFrameBegin((offset: number, _state: ScrollState) => {
      this.home.updateChromeVisibility(offset)
      return { offsetRemain: offset }
    })
    .onScrollIndex((start: number, end: number) => {
      this.visibleStart = start
      this.visibleEnd = end
    })
    .onScrollStop(() => this.captureScrollOffset())
    .onReachStart(() => this.home.showChrome())
    // 筛选切换时节点是在容器全透明阶段挂载的，不再叠一层自身淡变。
    .transition(this.contentOpacity === 0 ? TransitionEffect.IDENTITY : this.stateSwitchTransition)
  }

  @Builder
  private templateShortcut(template: ItemTemplate, title: Resource, description: Resource, icon: Resource) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Column({ space: $r('app.float.ds_space_6') }) {
        SymbolGlyph(icon)
          .fontSize($r('app.float.ds_icon_md'))
          .fontColor([$r('app.color.ds_text_primary')])
          .foregroundColor($r('app.color.ds_text_primary'))
        Text(title)
          .width('100%')
          .fontSize($r('app.float.ds_font_label_md'))
          .fontWeight(600)
          .fontColor($r('app.color.ds_text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(description)
          .width('100%')
          .fontSize($r('app.float.ds_font_micro'))
          .lineHeight($r('app.float.ds_line_height_micro'))
          .fontColor($r('app.color.ds_text_level_secondary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .layoutWeight(1)
    .height($r('app.float.ds_template_shortcut_height'))
    .padding($r('app.float.ds_space_md'))
    .borderRadius($r('app.float.ds_radius_none'))
    .backgroundColor($r('app.color.ds_surface_low'))
    .onClick(() => entrySheetViewModel.openNew(template))
  }

  @Builder
  private emptyVault() {
    Column({ space: $r('app.float.ds_space_24') }) {
      Image($r('app.media.ds_empty_entry'))
        .width($r('app.float.ds_empty_illustration_width'))
        .aspectRatio(428 / 434)
        .objectFit(ImageFit.Contain)

      Text($r('app.string.entry_empty_title'))
        .fontSize($r('app.float.ds_font_headline_md'))
        .fontWeight(600)
        .fontColor($r('app.color.ds_text_primary'))

      Text($r('app.string.entry_empty_body'))
        .width($r('app.float.ds_empty_body_width'))
        .textAlign(TextAlign.Center)
        .fontSize($r('app.float.ds_font_body_sm'))
        .lineHeight($r('app.float.ds_line_height_body_sm'))
        .fontColor($r('app.color.ds_text_level_secondary'))
      if (!this.readOnly) {
        Row({ space: $r('app.float.ds_space_sm') }) {
          this.templateShortcut(ItemTemplate.Login, $r('app.string.login_template'),
            $r('app.string.login_template_description'), $r('app.string.symbol_key'))
          this.templateShortcut(ItemTemplate.Password, $r('app.string.password_template'),
            $r('app.string.password_template_description'), $r('app.string.symbol_key'))
          this.templateShortcut(ItemTemplate.SecureNote, $r('app.string.secure_note_template'),
            $r('app.string.secure_note_template_description'), $r('app.string.symbol_notes'))
        }
        .width('100%')

        DsButton({
          label: $r('app.string.new_entry'),
          variant: DsButtonVariant.Filled,
          buttonSize: DsControlSize.Medium,
          onTap: () => this.openTemplatePicker(''),
        })
      }
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .padding({
      top: $r('app.float.ds_space_16'),
      bottom: $r('app.float.ds_space_16'),
      left: $r('app.float.ds_space_24'),
      right: $r('app.float.ds_space_24'),
    })
    // 筛选切换时节点是在容器全透明阶段挂载的，不再叠一层自身淡变。
    .transition(this.contentOpacity === 0 ? TransitionEffect.IDENTITY : this.stateSwitchTransition)
  }

  @Computed
  get emptyTitle(): ResourceStr {
    if (this.home.isFavoritesMode) {
      return $r('app.string.entry_favorites_empty_title')
    }
    if (this.home.isArchivedMode) {
      return $r('app.string.entry_archived_empty_title')
    }
    return $r('app.string.entry_search_no_result_title')
  }

  @Builder
  private emptyFiltered() {
    Column({ space: $r('app.float.ds_space_16') }) {
      Image(this.home.searchQuery.length > 0
        ? $r('app.media.ds_empty_entry_search') : $r('app.media.ds_empty_entry'))
        .width($r('app.float.ds_empty_illustration_width'))
        .aspectRatio(this.home.searchQuery.length > 0 ? 474 / 454 : 428 / 434)
        .objectFit(ImageFit.Contain)

      Text(this.emptyTitle)
        .fontSize($r('app.float.ds_font_headline_md'))
        .fontWeight(600)
        .fontColor($r('app.color.ds_text_primary'))

      if (this.home.searchQuery.length > 0 || this.home.isAllMode) {
        Text($r('app.string.entry_search_no_result_body'))
          .fontSize($r('app.float.ds_font_body_sm'))
          .fontColor($r('app.color.ds_text_level_secondary'))
      }

      DsButton({
        label: this.home.searchQuery.length > 0 || !this.home.isAllMode
          ? $r('app.string.entry_clear_filter') : $r('app.string.entry_view_all'),
        variant: DsButtonVariant.Filled,
        tone: DsButtonTone.Default,
        buttonSize: DsControlSize.Medium,
        onTap: () => this.home.clearFilters(),
      })
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .padding({
      top: $r('app.float.ds_space_16'),
      bottom: $r('app.float.ds_space_16'),
      left: $r('app.float.ds_space_24'),
      right: $r('app.float.ds_space_24'),
    })
    // 筛选切换时节点是在容器全透明阶段挂载的，不再叠一层自身淡变。
    .transition(this.contentOpacity === 0 ? TransitionEffect.IDENTITY : this.stateSwitchTransition)
  }

  @LocalBuilder
  private batchActions() {
    Row({ space: $r('app.float.ds_space_sm') }) {
      Row() {
        DsButton({
          label: this.batchArchiveLabel,
          variant: DsButtonVariant.Filled,
          tone: DsButtonTone.Default,
          buttonSize: DsControlSize.Medium,
          fullWidth: true,
          onTap: () => this.archiveSelection(),
        })
      }
      .layoutWeight(1)

      Row() {
        DsButton({
          label: $r('app.string.entry_batch_delete'),
          variant: DsButtonVariant.Filled,
          tone: DsButtonTone.Default,
          buttonSize: DsControlSize.Medium,
          fullWidth: true,
          backgroundColorOverride: $r('app.color.ds_error_container'),
          contentColorOverride: $r('app.color.ds_on_error_container'),
          onTap: () => this.openDeleteDialog(undefined),
        })
      }
      .layoutWeight(1)
    }
    .width('100%')
  }

  // 智感握姿换侧：左右两个按钮条件渲染，各自沿所在侧滑出/滑入，由框架同步两段过渡。
  @Builder
  private newEntryFab(edge: TransitionEdge) {
    Stack() {
      DsButton({
        variant: DsButtonVariant.Filled,
        tone: DsButtonTone.Primary,
        buttonSize: DsControlSize.Large,
        iconOnly: true,
        leadingIcon: $r('app.string.symbol_add'),
        controlHeightOverride: $r('app.float.ds_cta_height'),
        iconSizeOverride: $r('app.float.ds_icon_md'),
        accessibilityLabelResource: $r('app.string.new_entry'),
        onTap: () => this.openTemplatePicker(''),
      })
    }
    .width($r('app.float.ds_cta_height'))
    .height($r('app.float.ds_cta_height'))
    .margin({
      left: $r('app.float.ds_gutter'),
      right: $r('app.float.ds_gutter'),
      bottom: this.bottomAvoidHeight,
    })
    .onAppear(() => {
      this.fabHasAppeared = true
    })
    .transition(TransitionEffect.move(edge)
      .combine(TransitionEffect.OPACITY)
      .animation({
        curve: this.fabHasAppeared
          ? AnimationTokens.FAB_SIDE_MOVE_CURVE
          : AnimationTokens.FAB_FIRST_APPEAR_CURVE,
      }))
  }

  @Builder
  private templatePickerSheet() {
    EntryTemplatePicker({
      onContentHeightChange: (heightVp: number) => this.templatePickerContentHeight = heightVp,
      onPicked: (template: ItemTemplate) => {
        this.pickedTemplate = template
        this.templatePickerVisible = false
      },
      onStartBlank: () => {
        this.pickedTemplate = ItemTemplate.Login
        this.pickedSkipRecent = true
        this.templatePickerVisible = false
      },
      onClose: () => this.templatePickerVisible = false,
    })
  }

  // 须在组件上下文内调用契约供给的 WrappedBuilder：直接传全局 @Builder 引用会丢失渲染上下文。
  @Builder
  private vaultTitleRow() {
    vaultTabChrome.titleRowBuilder!.builder()
  }

  @Builder
  private vaultBottomRow() {
    vaultTabChrome.bottomRowBuilder!.builder()
  }

  @Computed
  get titleBarOptions(): HdsNavigationTitleBarOptions {
    return {
      avoidLayoutSafeArea: true,
      enableComponentSafeArea: true,
      style: {
        scrollEffectOpts: {
          enableScrollEffect: true,
          scrollEffectType: ScrollEffectType.GRADIENT_BLUR,
        },
        originalStyle: {
          backgroundStyle: {
            maskExtraHeight: VAULT_TITLE_BAR_MASK_EXTRA_HEIGHT_VP,
          },
        },
        systemMaterialEffect: {
          materialType: hdsMaterial.MaterialType.ADAPTIVE,
          materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE,
        },
      },
      content: {
        title: { mainTitle: '' },
        stackBuilder: (): void => this.vaultTitleRow(),
        bottomBuilder: this.session.vaultLocked
          ? undefined
          : {
            builder: (): void => this.vaultBottomRow(),
            height: this.home.batchMode ? 0 : VAULT_FILTER_BAR_HEIGHT_VP,
          },
      },
    }
  }

  // HdsNavigation 须与滚动 List 同组件，dynamicHideTitleBar 才能接管连续滑动。
  build() {
    HdsNavigation() {
      Stack({ alignContent: this.list.fabRight ? Alignment.BottomEnd : Alignment.BottomStart }) {
        Column() {
          if (this.app.hasRecentVault()) {
            if (!this.home.batchMode && this.readOnly) {
              this.readonlyNotice()
            }

            Stack() {
              Column() {
                if (this.list.items.length > 0) {
                  this.entryList()
                } else if (this.home.hasAnyEntry) {
                  this.emptyFiltered()
                } else {
                  this.emptyVault()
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
            .layoutWeight(1)
            .clip(true)
            .onAreaChange((_oldValue: Area, newValue: Area) => {
              this.contentWidthVp = Number(newValue.width)
            })
          }
        }
        .width('100%')
        .height('100%')

        if (this.home.batchMode) {
          DsBottomActionBar({
            includeSafeArea: true,
            onHeightChange: (height: number) => {
              this.batchBarHeight = height
            },
            contentBuilder: this.batchActions,
          })
        } else if (this.showNewEntryFab && !this.home.chromeHidden) {
          if (this.list.fabRight) {
            this.newEntryFab(TransitionEdge.END)
          } else {
            this.newEntryFab(TransitionEdge.START)
          }
        }

        if (this.app.hasRecentVault()) {
          Stack()
            .width(0)
            .height(0)
            .bindSheet($$this.templatePickerVisible, this.templatePickerSheet(), dsSheetOptions({
              // 按卡片行数定高；不可调，因此不画拖拽条。
              detents: [this.templatePickerDetent],
              onDisappear: () => this.onTemplatePickerDisappeared(),
            }))

        }
      }
      .width('100%')
      .height('100%')
      // 内容横移超出页面的部分在容器层裁掉。
      .clip(true)
    }
    .width('100%')
    .height('100%')
    .hideBackButton(true)
    .titleBar(this.titleBarOptions)
    .bindToScrollable([this.scroller])
    .titleMode(HdsNavigationTitleMode.MINI)
    .dynamicHideTitleBar({
      hideTitleArea: false,
      hideBottomBuilder: true,
      hideStatusBar: false,
      mode: HideMode.SCROLL_UP,
    })
    .mode(NavigationMode.Stack)
    .backgroundColor($r('app.color.ds_surface_canvas'))
  }
}

// 下一帧回调：列表重建后等布局完成再滚动，避免命令落在旧内容上。
class HomeScrollFrameCallback extends FrameCallback {
  private readonly action: () => void

  constructor(action: () => void) {
    super()
    this.action = action
  }

  onFrame(_frameTimeInNano: number): void {
    this.action()
  }
}
