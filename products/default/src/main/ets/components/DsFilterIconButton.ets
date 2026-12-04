import { DsBadge, DsBadgeSize } from './DsBadge'
import { DsButton, DsButtonVariant } from './DsButton'
import { dsMenuOptions } from './DsContextMenu'
import { DsControlSize } from './DsControlSize'

// 筛选行图标按钮：图标固定次级色，偏离默认时右上角显示圆点，并给按钮垫一层强调底色。
// 菜单入口用 @BuilderParam，跨组件传入时仍保留声明处的 this。
@ComponentV2
export struct DsFilterIconButton {
  @Require @Param icon: Resource
  @Require @Param accessibilityLabel: Resource
  @Param active: boolean = false
  @Param boxSize: Length = $r('app.float.ds_button_small_height')
  @BuilderParam menuBuilder?: () => void
  @Event onTap: () => void = () => {
  }

  // 菜单 builder 再下沉一层会丢掉 @Builder 身份，这里用本组件的 @LocalBuilder 转发。
  @LocalBuilder
  private menu() {
    if (this.menuBuilder !== undefined) {
      this.menuBuilder()
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      DsButton({
        variant: DsButtonVariant.Text,
        buttonSize: DsControlSize.Small,
        iconOnly: true,
        leadingIcon: this.icon,
        iconSizeOverride: $r('app.float.ds_icon_sm'),
        iconColorOverride: $r('app.color.ds_text_level_secondary'),
        accessibilityLabelResource: this.accessibilityLabel,
        menuBuilder: this.menuBuilder !== undefined ? this.menu : undefined,
        menuOptions: this.menuBuilder !== undefined ? dsMenuOptions(Placement.BottomRight) : undefined,
        onTap: () => this.onTap(),
      })

      if (this.active) {
        DsBadge({ badgeSize: DsBadgeSize.Medium })
          .margin({ top: -2, right: -2 })
      }
    }
    .width(this.boxSize)
    .height(this.boxSize)
    .backgroundColor(this.active ? $r('app.color.ds_overlay_muted') : Color.Transparent)
    .clip(false)
  }
}
