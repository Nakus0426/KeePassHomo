// 从风险详情进入条目编辑时的落点：只表达编辑器要定位的字段，不依赖安全中心类型。
export enum EntryRepairTarget {
  None,
  Password,
  Url,
  Credential,
}
