# ArkTS 与 ArkUI 编码细则

本文件承接 `CLAUDE.md` 中的代码级细则，改代码前按需读取。

## 编码规范

- 避免多层嵌套，提前返回
- 单一职责，Ability 仅处理生命周期和窗口初始化，业务 UI 放在 Page 或 Component 中
- 页面文件组织：一个 `.ets` 文件只允许定义一个页面（`@Component`/`@ComponentV2` 页面结构体），禁止将多个页面集中在 `*Pages.ets` 或单个页面文件中。仅在当前页面内复用的组件、Builder 和页面辅助组件可与页面同文件；被多个页面复用时再拆到独立文件。
- ArkUI 组件使用 `@Entry`、`@Component`、`@Builder` 等既有声明式模式
- 给 `@BuilderParam` 传内容时必须委托给 `@Builder` 方法，禁止在箭头函数内直接构造自定义组件，否则运行时会报 `class constructor cannot called without 'new'`
- 跨组件传递的本地 builder 一律用 `@LocalBuilder` 声明并传方法引用（`content: this.xxxBuilder`）；普通 `@Builder` 的 `this` 指向调用方组件，父组件状态读不到、插槽内容空白且不报错。详见 `docs/arkui-builder-slot.md`
- Repeat 列表与自定义组件或 `@Builder` 混用时，必须把 `RepeatItem` 整体传入，禁止只传 `item.item` 或其字段（复用节点不会刷新）；列表文本不要包在 `@Builder` 里。详见 `docs/arkui-repeat-reuse.md`
- `build()` 中只描述 UI 结构，避免执行副作用、复杂计算或异步操作
- 状态必须使用与生命周期匹配的 ArkUI 状态装饰器或项目现有状态容器
- 注册的监听器、媒体查询和系统回调必须在对应生命周期中注销
- 颜色、字符串、尺寸、图片和 profile 配置优先放入 `resources`，禁止在 UI 代码中重复硬编码
- 页面路由统一使用 `main_pages.json` 和项目现有路由常量维护
- 多设备布局优先复用现有自适应、响应式模块，不在页面中散落设备型号判断
- 尺寸使用 `vp`，文字尺寸使用 `fp`；仅在平台接口明确要求时使用像素值
- 公共能力放入 `common`；只服务单一业务模块的代码留在所属模块
- 导出模块公共符号时同步维护对应 `Index.ets`
- 使用 `@kit.*` 导入系统能力；新增 API 前确认目标 API 26 可用
- 异步错误必须显式处理并使用 `hilog` 记录有用上下文，不允许静默失败
- 遵循修改文件的现有格式，禁止借机批量格式化无关代码
- 优先降低重复遍历和不必要的状态更新，避免在高频 UI 生命周期中创建临时对象
- `TabSegmentButtonV2` 与 `Tabs` 联动的切换动画有固定接线约束（状态拆分、`changeIndex`、位移挂点），动手前先读
  `docs/arkui-segment-tabs-animation.md`
- 卡片、输入框等容器常态不描边，层次由 `ds_surface_*` 底色差表达；聚焦与错误态描边、分隔线与设计稿卡面皮肤例外
- 改 UI 前先读设计稿对应页面；不得按 HarmonyOS 原生视觉自行发挥

## 注释规范

- 只写代码本身读不出来的信息：非显而易见的约束、平台或 API 限制、安全理由、权衡取舍、功能当前状态
- 禁止复述符号名或字段名的 JSDoc、`@param`/`@returns` 逐参数复述、文件头名称说明、装饰性分节横线
- 禁止解释「为什么这么写」的推导过程与历史演变，禁止保留被注释掉的代码
- 单条注释最多 2 行；需要更长说明的内容写入 `AGENTS.md` 或 `docs/`，代码内只留结论
- 优先使用单行 `//`；仅导出给其他模块使用的公共契约允许保留一行语义说明，非导出符号不加注释
- 注释使用简体中文，技术标识符保留英文；`// @SuppressWarnings` 等编译或检查抑制指令原样保留

## 配置与资源规范

- 应用级配置放在 `AppScope`，模块级配置放在对应模块 `src/main/module.json5`
- 颜色、间距、圆角、字号和控件尺寸按《设计系统规范》使用 `app.color.ds_*` 与 `app.float.ds_*`；新增 Token 必须与变量同名（`ds_` + snake_case），并同步维护 `resources/base` 与 `resources/dark`
- `sys.color.*` 与 `sys.float.*` 仅用于透明、系统控件默认外观和平台接口必需值；不得用于设计系统表面、文字、业务状态与控件尺寸
- 仅当配置 schema 无法引用应用资源（例如启动窗口配置）时，才允许直接写颜色值，并在修改处记录原因
- 删除已无引用的应用资源；不得因数值与系统资源相同而替换设计系统 Token；不确定设计稿语义时先读设计稿，不凭名称猜测
- 深浅色资源使用 `resources/base` 与 `resources/dark` 的同名资源覆盖机制
- 不同设备资源使用 HarmonyOS 限定词目录，不在运行时手写资源选择逻辑
- 字符串资源按页面或功能拆分到 `resources/*/element/string_<scope>.json`；跨页面共用文案放入 `string_common.json`，无法归属单一页面的文案也放入公共资源；所有文件根节点保持 `string`，资源 key 保持全局唯一。
- `json5`、资源名、模块名和引用必须满足 HarmonyOS 命名及 schema 约束
- 修改图标、启动页、权限或 Ability 配置时，检查 AppScope 与模块配置的覆盖优先级
- 禁止手动修改 `build`、`oh_modules` 等生成目录
