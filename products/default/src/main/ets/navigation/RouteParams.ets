// 路由入参仅承载非敏感定位信息，敏感数据不经过路由参数
export interface WelcomeParam {
  showBack: boolean
}

// 风险列表入参：只带类型筛选项（空串表示全部风险），不携带任何条目数据。
export interface SecurityRiskListParam {
  type: string
}
