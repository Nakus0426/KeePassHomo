import { AnimationTokens, measureVp } from '@ohos/common'
import { ResUtil } from '@pura/harmony-utils'
import { DsCheckbox } from '../../components/DsCheckbox'
import { EntryAvatar } from '../../components/EntryAvatar'
import { FavoriteToggle } from '../../components/FavoriteToggle'
import { EntryListItem, EntryRowModel } from '../../viewmodel/EntryRowModel'
import { VaultHomeViewModel, vaultHomeViewModel } from '../../viewmodel/VaultHomeViewModel'
import { DsControlSize } from '../../components/DsControlSize'

interface TextHit {
  before: string
  hit: string
  after: string
}

// 行内两种文本（标题 / 副标题）的样式在此集中，命中与未命中两条路径共用。
@Extend(Text)
function entryTitleText() {
  .width('100%')
  .fontSize($r('app.float.ds_font_title'))
  .fontWeight(600)
  .fontColor($r('app.color.ds_text_primary'))
  .maxLines(1)
  .textOverflow({ overflow: TextOverflow.Ellipsis })
}

@Extend(Text)
function entrySubtitleText() {
  .width('100%')
  .fontSize($r('app.float.ds_font_body_sm'))
  // @Extend 是编译期样式，不持有组件节点，不能使用 attributeModifier；直接取透明度层级资源。
  .fontColor($r('app.color.ds_text_level_secondary'))
  .maxLines(1)
  .textOverflow({ overflow: TextOverflow.Ellipsis })
}

@Extend(Span)
function searchHitSpan() {
  .fontColor($r('app.color.ds_on_primary'))
  .textBackgroundStyle({ color: $r('app.color.ds_primary'), radius: 0 })
}

// 密集条目行：只渲染行模型与本地点击，业务动作由首页统一编排。
@ComponentV2
export struct VaultEntryRow {
  // Repeat 只把 RepeatItem 整体的变化传给子组件；行数据必须经 item 读取才能跟随刷新。
  @Require @Param item: RepeatItem<EntryListItem>
  @Param favoriteEnabled: boolean = true
  @Local private home: VaultHomeViewModel = vaultHomeViewModel
  @Event onRowClick: () => void = () => {
  }
  @Event onFavoriteToggle: (next: boolean) => void = () => {
  }
  @Local private hovered: boolean = false
  @Local private pressed: boolean = false
  // 命中片段按行缓存，行重绘（hover、按压、勾选）时不再重复切分文本。
  @Local private titleHit: TextHit = { before: '', hit: '', after: '' }
  @Local private subtitleHit: TextHit = { before: '', hit: '', after: '' }

  get row(): EntryRowModel {
    return this.item.item.row!
  }

  @Computed
  get checkboxSlot(): number {
    return measureVp(this.getUIContext(), $r('app.float.ds_checkbox_size_sm'))
  }

  @Computed
  get inlineGap(): number {
    return measureVp(this.getUIContext(), $r('app.float.ds_space_md'))
  }

  // pen 条目行尾部：收藏 44 + 间距 12 + 箭头 24 + 间距 12。
  @Computed
  get trailingInset(): number {
    return measureVp(this.getUIContext(), $r('app.float.ds_button_height'))
      + measureVp(this.getUIContext(), $r('app.float.ds_entry_action_icon'))
      + this.inlineGap * 2
  }

  get selected(): boolean {
    return this.home.batchMode && this.home.isSelected(this.row.uuid)
  }

  aboutToAppear(): void {
    this.row.ensureAvatar()
    this.row.ensureSubtitle()
    this.refreshHits()
  }

  @Monitor('item.item')
  onItemChanged(): void {
    this.row.ensureAvatar()
    this.row.ensureSubtitle()
    this.refreshHits()
  }

  @Monitor('home.searchQuery')
  onSearchQueryChanged(): void {
    this.refreshHits()
  }

  private refreshHits(): void {
    const query: string = this.home.normalizedQuery
    this.titleHit = this.hit(this.row.title, query)
    this.subtitleHit = this.hit(this.subtitleText(), query)
  }

  // 搜索命中片段：只取第一处，命中文字用主色底 + 反白字标出；未命中时整段作为 before。
  private hit(text: string, query: string): TextHit {
    if (query.length === 0) {
      return { before: text, hit: '', after: '' }
    }
    const index: number = text.toLocaleLowerCase().indexOf(query)
    if (index < 0) {
      return { before: text, hit: '', after: '' }
    }
    return {
      before: text.slice(0, index),
      hit: text.slice(index, index + query.length),
      after: text.slice(index + query.length),
    }
  }

  private subtitleText(): string {
    return typeof this.row.subtitle === 'string'
      ? this.row.subtitle : ResUtil.getStringSync(this.row.subtitle)
  }

  build() {
    Stack({ alignContent: Alignment.End }) {
      Row() {
        // 复选框槽常态用负外边距抵消自身宽度：进出多选时与内容同向横移，不裁剪以保留 3vp 状态环。
        Row() {
          DsCheckbox({
            checked: this.selected,
            checkboxSize: DsControlSize.Small,
            hovered: this.hovered,
            pressed: this.pressed,
          })
        }
        .width(this.checkboxSlot)
        .margin({
          left: this.home.batchMode ? 0 : -(this.checkboxSlot + this.inlineGap),
          right: this.inlineGap,
        })
        .opacity(this.home.batchMode ? 1 : 0)
        .accessibilityLevel(this.home.batchMode ? 'auto' : 'no-hide-descendants')
        .animation(AnimationTokens.FEEDBACK_ANIMATION)

        EntryAvatar({
          title: this.row.title,
          avatarData: this.row.avatarData,
          avatarSize: $r('app.float.ds_entry_avatar_size'),
          initialsFontSize: $r('app.float.ds_font_label_sm'),
          initialsFontWeight: 600,
          square: true,
        })

        Column({ space: $r('app.float.ds_space_2') }) {
          // 标题与副标题直接写在 build 里：@Builder 包一层后，Repeat 复用节点时文本不会随 item 更新。
          Text() {
            Span(this.titleHit.before)
            Span(this.titleHit.hit)
              .searchHitSpan()
            Span(this.titleHit.after)
          }
          .entryTitleText()

          Text() {
            Span(this.subtitleHit.before)
            Span(this.subtitleHit.hit)
              .searchHitSpan()
            Span(this.subtitleHit.after)
          }
          .entrySubtitleText()
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        // 尾部操作区叠放在行尾，文本右让位随之收放，批量态文本区宽度与 pen 一致。
        .margin({
          left: this.inlineGap,
          right: this.home.batchMode ? 0 : this.trailingInset,
        })
        .animation(AnimationTokens.FEEDBACK_ANIMATION)
      }
      .width('100%')
      .height('100%')
      .alignItems(VerticalAlign.Center)

      Row({ space: $r('app.float.ds_space_md') }) {
        FavoriteToggle({
          favorite: this.row.favorite,
          clickable: this.favoriteEnabled,
          onToggle: (next: boolean) => this.onFavoriteToggle(next),
        })

        SymbolGlyph($r('app.string.symbol_chevron_right'))
          .fontSize($r('app.float.ds_entry_action_icon'))
          .fontColor([$r('app.color.ds_text_level_tertiary')])
          .foregroundColor($r('app.color.ds_text_level_tertiary'))
      }
      .opacity(this.home.batchMode ? 0 : 1)
      .hitTestBehavior(this.home.batchMode ? HitTestMode.None : HitTestMode.Default)
      .accessibilityLevel(this.home.batchMode ? 'no-hide-descendants' : 'auto')
      .animation(AnimationTokens.FEEDBACK_ANIMATION)
    }
    .width('100%')
    .clip(true)
    .height($r('app.float.ds_entry_row_height'))
    .padding({ left: $r('app.float.ds_gutter'), right: $r('app.float.ds_gutter') })
    .backgroundColor(this.pressed
      ? $r('app.color.ds_surface_highest')
      : (this.hovered || this.selected ? $r('app.color.ds_surface_hover') : $r('app.color.ds_surface_canvas')))
    // 离场收高与倒塌由 DsListRowMotion 承担，这里只保留底色切换的反馈动画。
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
