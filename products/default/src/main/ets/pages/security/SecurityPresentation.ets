import { AuditIssueType, AuditSeverity } from '@ohos/common'
import { ResUtil } from '@pura/harmony-utils'
import { DsRiskRowTone } from '../../components/DsRiskRow'
import { DsTextTone } from '../../components/DsTextStyle'
import { EntryRepairTarget } from '../../viewmodel/EntryRepairTarget'

// 严重度 → 语义文字语气：严重 error、警告 warning、提示中性，与设计稿一致。
// 分类卡与风险行都从这里取，避免各自维护一份映射。
export function severityTextTone(severity: AuditSeverity | undefined): DsTextTone {
  switch (severity) {
    case AuditSeverity.Critical:
      return DsTextTone.Error
    case AuditSeverity.Warning:
      return DsTextTone.Warning
    default:
      return DsTextTone.Neutral
  }
}

export function severityRowTone(severity: AuditSeverity): DsRiskRowTone {
  switch (severityTextTone(severity)) {
    case DsTextTone.Error:
      return DsRiskRowTone.Severe
    case DsTextTone.Warning:
      return DsRiskRowTone.Warning
    default:
      return DsRiskRowTone.Hint
  }
}

// 修复入口落点：密码类进密码字段并自动开生成器，HTTP 进网址，重复条目进凭据区；
// 到期日与 TOTP 的编辑能力尚未接入，暂时保持普通编辑入口。
export function riskRepairTarget(type: AuditIssueType): EntryRepairTarget {
  switch (type) {
    case AuditIssueType.Breached:
    case AuditIssueType.WeakPassword:
    case AuditIssueType.ReusedPassword:
    case AuditIssueType.OldPassword:
      return EntryRepairTarget.Password
    case AuditIssueType.InsecureHttp:
      return EntryRepairTarget.Url
    case AuditIssueType.DuplicateEntry:
      return EntryRepairTarget.Credential
    default:
      return EntryRepairTarget.None
  }
}

// 风险详情卡：底色与内容色都按严重度取语义容器，提示级落回中性面底。
export function riskCardColor(severity: AuditSeverity): ResourceColor {
  switch (severity) {
    case AuditSeverity.Critical:
      return $r('app.color.ds_error_container')
    case AuditSeverity.Warning:
      return $r('app.color.ds_warning_container')
    default:
      return $r('app.color.ds_surface_low')
  }
}

export function riskContentColor(severity: AuditSeverity): ResourceColor {
  switch (severity) {
    case AuditSeverity.Critical:
      return $r('app.color.ds_on_error_container')
    case AuditSeverity.Warning:
      return $r('app.color.ds_on_warning_container')
    default:
      return $r('app.color.ds_text_primary')
  }
}

// 风险解释与修复动作按类型取设计稿文案，详情页不自行拼句子。
export function riskExplanation(type: AuditIssueType): Resource {
  switch (type) {
    case AuditIssueType.Breached:
      return $r('app.string.security_risk_explanation_breached')
    case AuditIssueType.WeakPassword:
      return $r('app.string.security_risk_explanation_weak')
    case AuditIssueType.ReusedPassword:
      return $r('app.string.security_risk_explanation_reused')
    case AuditIssueType.OldPassword:
      return $r('app.string.security_risk_explanation_old')
    case AuditIssueType.ExpiredItem:
      return $r('app.string.security_risk_explanation_expired')
    case AuditIssueType.DuplicateEntry:
      return $r('app.string.security_risk_explanation_duplicate')
    case AuditIssueType.InsecureHttp:
      return $r('app.string.security_risk_explanation_http')
    default:
      return $r('app.string.security_risk_explanation_totp')
  }
}

export function riskActionLabel(type: AuditIssueType): Resource {
  switch (type) {
    case AuditIssueType.Breached:
      return $r('app.string.security_risk_action_breached')
    case AuditIssueType.WeakPassword:
      return $r('app.string.security_risk_action_weak')
    case AuditIssueType.ReusedPassword:
      return $r('app.string.security_risk_action_reused')
    case AuditIssueType.OldPassword:
      return $r('app.string.security_risk_action_old')
    case AuditIssueType.ExpiredItem:
      return $r('app.string.security_risk_action_expired')
    case AuditIssueType.DuplicateEntry:
      return $r('app.string.security_risk_action_duplicate')
    case AuditIssueType.InsecureHttp:
      return $r('app.string.security_risk_action_http')
    default:
      return $r('app.string.security_risk_action_totp')
  }
}

export function severityLabel(severity: AuditSeverity): Resource {
  switch (severity) {
    case AuditSeverity.Critical:
      return $r('app.string.security_filter_critical')
    case AuditSeverity.Warning:
      return $r('app.string.security_filter_warning')
    default:
      return $r('app.string.security_filter_hint')
  }
}

const DAY_MS: number = 24 * 60 * 60 * 1000

// 相对时间：刚刚 / N 天前 / N 个月前 / N 年前，与设计稿列表右列一致。
// 返回已格式化的字符串，便于再嵌入 security_scan_meta 的 %s 占位符。
export function relativeTime(timestamp: number, now: number): string {
  if (timestamp <= 0) {
    return ''
  }
  const elapsed: number = Math.max(0, now - timestamp)
  const days: number = Math.floor(elapsed / DAY_MS)
  if (days < 1) {
    return ResUtil.getStringSync($r('app.string.security_time_just_now'))
  }
  if (days < 30) {
    return ResUtil.getStringSync($r('app.string.security_time_days'), [days])
  }
  const months: number = Math.floor(days / 30)
  if (months < 12) {
    return ResUtil.getStringSync($r('app.string.security_time_months'), [months])
  }
  return ResUtil.getStringSync($r('app.string.security_time_years'), [Math.floor(days / 365)])
}
