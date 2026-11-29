# Repeat 列表的更新与复用规则

Repeat 会缓存并复用子组件节点。踩过的坑集中在「谁知道数据变了」这一点上，以下规则来自官方《Repeat：可复用的循环渲染》与库页列表的实际修复。

## 1. 必须整体传 RepeatItem

Repeat 与自定义组件或 `@Builder` 混用时，只传 `RepeatItem.item`、`item.item.row` 或其中的字段，参数变化不会引起 UI 刷新；必须把 `RepeatItem` 整体传入，组件内部再经 `item.item` 读取。

```typescript
// 错误：节点复用到别的条目时，标题、头像、高亮会停在旧值
VaultEntryRow({ row: item.item.row! })

// 正确：组件收 RepeatItem，内部经 item.item.row 读取
VaultEntryRow({ item: item })
```

模板节点会在不同 template 类型之间复用，`item.item` 可能是别的列表项类型；跨模板读取时按 `item.item.kind` 判型，不要假定类型，也不要在 `@Builder` 里直接传某个模型对象（复用到另一类列表项时会读到 `undefined`）。只在单一模板内实例化的组件可以直接取对应字段。

## 2. 文本内容不要包在 @Builder 里

`@Builder` 的值参数不会随 `RepeatItem` 更新。标题、副标题这类由 item 数据拼出来的文本，直接写在 `build()` 中；实测同一行里头像（直接写在 build）会更新、包在 `@Builder` 里的标题不更新。

高亮 Span 同理，直接内联在 `Text()` 中，不要经 `@Builder` 中转。

## 3. 派生值不要依赖 @Computed

`@Computed` 在节点复用与同一同步 tick 内可能返回旧值：

- 组件复用到另一条目时，`@Computed` 首字、命中片段会保留上一条目的结果；纯派生值用普通 getter 在渲染时现算。
- ViewModel 里的 `@Computed isSearching` 在「先赋值为空、紧接着同步 rebuild」时会返回旧值，导致 rebuild 走错分支；这类即时判断用普通 getter，或直接读原始字段。

## 4. 本地状态只留给确实需要的场景

复用节点不会重新执行 `aboutToAppear`。纯派生值直接写在 build（或按需用普通 getter），不要复制一份到 `@Local`；只有重算成本高、或依赖异步与生命周期的状态，才用 `@Monitor` + `@Local` 重算。命中片段这类每行多次读取的值，可在 `@Monitor('item.item')` 与查询变化时算一次存本地，避免每次重绘重复切分；查询本身始终以 ViewModel 为唯一来源，不要再复制进行模型。

## 5. 排查顺序

遇到「列表某些字段不刷新」时，先按下面顺序查，不要先怀疑计算逻辑：

1. 子组件是否收到 `RepeatItem` 整体；
2. 出问题的内容是否包在 `@Builder` 里；
3. 派生值是否由 `@Computed` 缓存；
4. 复用节点的本地状态是否有 `@Monitor` 重算。
