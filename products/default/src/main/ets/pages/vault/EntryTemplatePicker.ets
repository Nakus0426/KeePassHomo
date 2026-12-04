import { ItemTemplate } from '@ohos/common'
import { AppViewModel, appViewModel } from '../../viewmodel/AppViewModel'
import {
  definitionFor,
  ItemTemplateDefinition,
  TEMPLATE_DEFINITIONS,
} from '../../model/EntryTemplateCatalog'
import { DsButton, DsButtonVariant } from '../../components/DsButton'
import { DsTag, DsTagSize, DsTagTone } from '../../components/DsTag'
import { DsHalfModalSheet } from '../../components/DsHalfModalSheet'
import { DsPickCard } from '../../components/DsPickCard'
import { DsTemplateIcon } from '../../components/DsTemplateIcon'

// 窄屏一行 2 个，宽屏一行最多 3 个；按组件宽度切档，宽度由列数均分。
const TEMPLATE_CARD_COLUMNS: GridRowColumnOption = {
  xs: 2,
  sm: 2,
  md: 3,
  lg: 3,
  xl: 3,
  xxl: 3,
}
const TEMPLATE_CARD_BREAKPOINTS: string[] = ['320vp', '600vp', '840vp']

// 模板卡：图标独占首行，标题 / 说明 / 字段摘要在图标下方占满卡片宽度。
@ComponentV2
struct TemplateCard {
  @Require @Param definition: ItemTemplateDefinition
  @Param recent: boolean = false
  @Event onPick: (template: ItemTemplate) => void = () => {
  }

  @LocalBuilder
  private cardContent() {
    Row() {
      DsTemplateIcon({ source: this.definition.icon })

      Blank()

      if (this.recent) {
        DsTag({
          tone: DsTagTone.Default,
          tagSize: DsTagSize.Medium,
          text: $r('app.string.template_recent_badge'),
        })
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)

    Text(this.definition.name)
      .width('100%')
      .fontSize($r('app.float.ds_font_title'))
      .fontWeight(600)
      .fontColor($r('app.color.ds_text_primary'))
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })

    Text(this.definition.description)
      .width('100%')
      .fontSize($r('app.float.ds_font_body_sm'))
      .fontColor($r('app.color.ds_text_level_secondary'))
      .maxLines(2)
      .textOverflow({ overflow: TextOverflow.Ellipsis })

    Text(this.definition.summary)
      .width('100%')
      .fontSize($r('app.float.ds_font_label_sm'))
      .fontColor($r('app.color.ds_text_level_tertiary'))
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
  }

  build() {
    DsPickCard({
      onPick: () => this.onPick(this.definition.template),
      contentBuilder: this.cardContent,
    })
  }
}

// 模板选择是独立半模态：按 4.2 的选择/跳转场景例外，允许在其上再开编辑半模态。
@ComponentV2
export struct EntryTemplatePicker {
  // 内容实测高度回填给宿主，半模态按内容定高；卡片列数随宽度变化，不能写死。
  @Event onContentHeightChange: (heightVp: number) => void = (_heightVp: number) => {
  }
  @Event onPicked: (template: ItemTemplate) => void = () => {
  }
  // 空白条目由宿主决定对应的模板与是否计入最近使用，选择器只发意图。
  @Event onStartBlank: () => void = () => {
  }
  @Event onClose: () => void = () => {
  }
  private readonly app: AppViewModel = appViewModel
  // 绑定给标题栏渐变模糊：未绑定滚动容器时材质会常驻，内容还没上移就出现模糊带。
  private readonly scroller: Scroller = new Scroller()
  // 只在尺寸真的变化时回填，滚动与面板滑动引起的位置变化不再跨组件回调。
  private lastReportedHeightVp: number = 0

  aboutToAppear(): void {
    this.app.loadRecentTemplates()
  }

  // 最近使用排在最前（按使用时间倒序），其余保持定义表顺序。
  @Computed
  private get orderedDefinitions(): ItemTemplateDefinition[] {
    const recents: ItemTemplate[] = this.app.recentTemplates
    return recents.map((template: ItemTemplate) => definitionFor(template))
      .concat(TEMPLATE_DEFINITIONS.filter((definition: ItemTemplateDefinition) =>
      !recents.includes(definition.template)))
  }

  private isRecent(template: ItemTemplate): boolean {
    return this.app.recentTemplates.includes(template)
  }

  @LocalBuilder
  private bodyContent() {
    Scroll(this.scroller) {
      Column({ space: $r('app.float.ds_space_lg') }) {
        GridRow({
          columns: TEMPLATE_CARD_COLUMNS,
          gutter: { x: $r('app.float.ds_space_sm'), y: $r('app.float.ds_space_sm') },
          breakpoints: {
            value: TEMPLATE_CARD_BREAKPOINTS,
            reference: BreakpointsReference.ComponentSize,
          },
        }) {
          ForEach(this.orderedDefinitions, (definition: ItemTemplateDefinition) => {
            GridCol({ span: 1 }) {
              TemplateCard({
                definition: definition,
                recent: this.isRecent(definition.template),
                onPick: this.onPicked,
              })
            }
          }, (definition: ItemTemplateDefinition) =>
          `${definition.template}-${this.isRecent(definition.template) ? 'r' : ''}`)
        }
        .width('100%')

        DsButton({
          label: $r('app.string.start_blank_entry'),
          variant: DsButtonVariant.Text,
          fullWidth: true,
          onTap: () => this.onStartBlank(),
        })
      }
      .width('100%')
      .constraintSize({ maxWidth: $r('app.float.content_max_width') })
      .padding({
        top: $r('app.float.ds_space_16'),
        bottom: $r('app.float.ds_space_16'),
        left: $r('app.float.ds_space_16'),
        right: $r('app.float.ds_space_16'),
      })
      .alignItems(HorizontalAlign.Start)
      .onSizeChange((_oldValue: SizeOptions, newValue: SizeOptions) => {
        const heightVp: number = Number(newValue.height)
        if (heightVp !== this.lastReportedHeightVp) {
          this.lastReportedHeightVp = heightVp
          this.onContentHeightChange(heightVp)
        }
      })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    // alwaysEnabled：内容不足一屏时也由滚动容器接管竖向手势，避免上下滑动拖动整个半模态。
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true, effectEdge: EffectEdge.START | EffectEdge.END })
    .align(Alignment.Top)
    .clip(false)
  }

  build() {
    DsHalfModalSheet({
      title: $r('app.string.new_entry'),
      onClose: () => this.onClose(),
      scrollableScroller: this.scroller,
      bodyBuilder: this.bodyContent,
    })
  }
}
