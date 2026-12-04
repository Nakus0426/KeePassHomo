import { AuditSeverity } from '@ohos/common'
import { ResUtil } from '@pura/harmony-utils'
import { DsRiskRowTone } from '../../components/DsRiskRow'

// 严重度 → 行内文字语气：严重 error、警告 warning、提示 tertiary，与设计稿一致。
export function severityRowTone(severity: AuditSeverity): DsRiskRowTone {
  switch (severity) {
    case AuditSeverity.Critical:
      return DsRiskRowTone.Severe
    case AuditSeverity.Warning:
      return DsRiskRowTone.Warning
    default:
      return DsRiskRowTone.Hint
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
