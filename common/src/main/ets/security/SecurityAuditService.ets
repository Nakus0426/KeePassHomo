import {
  AuditCategorySummary,
  AuditFinding,
  AuditIssueType,
  AuditSeverity,
  ItemTemplate,
  SecurityAuditReport,
  SecurityAuditService,
  VaultEntry,
  VaultField,
} from '../vault/VaultContracts'
import { DateUtil } from '@pura/harmony-utils'
import { PasswordStrengthCalculator, StrengthLevel } from './PasswordStrengthCalculator'

// 旧密码阈值：最后修改时间超过一年即计入。
const OLD_PASSWORD_MS: number = 365 * 24 * 60 * 60 * 1000
const WEAK_PASSWORD_MIN_LENGTH: number = 10

// 评分口径（对齐设计稿的严重度标签）：
// 严重 −2 / 条（每类封顶 −12）、警告 −1 / 条（封顶 −10）、提示 −0.5 / 条（封顶 −6）。
function severityPenalty(severity: AuditSeverity): number {
  switch (severity) {
    case AuditSeverity.Critical:
      return 2
    case AuditSeverity.Warning:
      return 1
    default:
      return 0.5
  }
}

function severityCap(severity: AuditSeverity): number {
  switch (severity) {
    case AuditSeverity.Critical:
      return 12
    case AuditSeverity.Warning:
      return 10
    default:
      return 6
  }
}

function severityRank(severity: AuditSeverity): number {
  switch (severity) {
    case AuditSeverity.Critical:
      return 0
    case AuditSeverity.Warning:
      return 1
    default:
      return 2
  }
}

// 概览里的固定顺序。
const CATEGORY_ORDER: AuditIssueType[] = [
  AuditIssueType.Breached,
  AuditIssueType.WeakPassword,
  AuditIssueType.ReusedPassword,
  AuditIssueType.OldPassword,
  AuditIssueType.ExpiredItem,
  AuditIssueType.DuplicateEntry,
  AuditIssueType.InsecureHttp,
  AuditIssueType.MissingTotp,
]

export const AUDIT_CATEGORY_ORDER: AuditIssueType[] = CATEGORY_ORDER

export function auditSeverityOf(type: AuditIssueType): AuditSeverity {
  switch (type) {
    case AuditIssueType.Breached:
      return AuditSeverity.Critical
    case AuditIssueType.WeakPassword:
    case AuditIssueType.ReusedPassword:
    case AuditIssueType.ExpiredItem:
    case AuditIssueType.DuplicateEntry:
    case AuditIssueType.InsecureHttp:
      return AuditSeverity.Warning
    default:
      return AuditSeverity.Hint
  }
}

function fieldValue(entry: VaultEntry, name: string): string {
  for (const field of entry.fields) {
    if (field.name === name) {
      return field.value
    }
  }
  return ''
}

function hasTotpField(entry: VaultEntry): boolean {
  return entry.fields.some((field: VaultField) => field.name.toLocaleLowerCase().includes('otp'))
}

function normalized(value: string): string {
  return value.trim().toLocaleLowerCase()
}

interface PasswordBucket {
  password: string;
  entries: VaultEntry[];
}

interface DuplicateBucket {
  key: string;
  entries: VaultEntry[];
}

// 本地审计：全部规则离线执行，在线泄露检测不可用（available=false），由 UI 显示「未检测」。
// 评分 = 100 − Σ(按严重度每条扣分，按分类封顶)，四舍五入并夹到 0..100。
export class LocalSecurityAuditService implements SecurityAuditService {
  audit(entries: VaultEntry[], now: number): SecurityAuditReport {
    const findings: AuditFinding[] = []

    const passwordBuckets: Map<string, VaultEntry[]> = new Map()
    const duplicateBuckets: Map<string, VaultEntry[]> = new Map()

    for (const entry of entries) {
      const password: string = fieldValue(entry, 'Password')
      const url: string = fieldValue(entry, 'URL')
      if (password.length > 0) {
        const bucket: VaultEntry[] | undefined = passwordBuckets.get(password)
        if (bucket === undefined) {
          passwordBuckets.set(password, [entry])
        } else {
          bucket.push(entry)
        }
      }
      const title: string = normalized(entry.title)
      const userName: string = normalized(fieldValue(entry, 'UserName'))
      const normalizedUrl: string = normalized(url)
      const duplicateKey: string = `${title}|${userName}|${normalizedUrl}`
      if (title.length > 0 || normalizedUrl.length > 0 || userName.length > 0) {
        const bucket: VaultEntry[] | undefined = duplicateBuckets.get(duplicateKey)
        if (bucket === undefined) {
          duplicateBuckets.set(duplicateKey, [entry])
        } else {
          bucket.push(entry)
        }
      }
    }

    for (const entry of entries) {
      const password: string = fieldValue(entry, 'Password')
      const url: string = fieldValue(entry, 'URL')

      if (password.length > 0) {
        const level: StrengthLevel = PasswordStrengthCalculator.calculate(password)
        if (level <= StrengthLevel.Weak || password.length < WEAK_PASSWORD_MIN_LENGTH) {
          findings.push(this.finding(AuditIssueType.WeakPassword, entry, '密码强度偏低'))
        }

        const reused: VaultEntry[] | undefined = passwordBuckets.get(password)
        if (reused !== undefined && reused.length >= 2) {
          findings.push(this.finding(AuditIssueType.ReusedPassword, entry,
            `与另外 ${reused.length - 1} 个条目共用密码`,
            reused.filter((item: VaultEntry) => item.uuid !== entry.uuid)
              .map((item: VaultEntry) => item.uuid)))
        }

        if (entry.lastModifiedAt > 0 && now - entry.lastModifiedAt > OLD_PASSWORD_MS) {
          const years: number = Math.max(1, Math.floor((now - entry.lastModifiedAt) / OLD_PASSWORD_MS))
          findings.push(this.finding(AuditIssueType.OldPassword, entry, `密码已使用 ${years} 年`))
        }
      }

      if (entry.expiresAt > 0 && entry.expiresAt < now) {
        findings.push(this.finding(AuditIssueType.ExpiredItem, entry,
          `已于 ${DateUtil.getFormatDateStr(entry.expiresAt, 'yyyy-MM-dd')} 过期`))
      }

      if (url.toLocaleLowerCase().startsWith('http://')) {
        findings.push(this.finding(AuditIssueType.InsecureHttp, entry, '网址未加密，可能被窃听'))
      }

      if (entry.template === ItemTemplate.Login && !hasTotpField(entry)) {
        findings.push(this.finding(AuditIssueType.MissingTotp, entry, '未开启两步验证'))
      }
    }

    const duplicatedGroups: number = this.pushDuplicateFindings(duplicateBuckets, findings)

    // 列表按严重度优先、同级按标题排序，与安全中心「严重问题优先」的约定一致。
    findings.sort((left: AuditFinding, right: AuditFinding): number => {
      const rank: number = severityRank(left.severity) - severityRank(right.severity)
      return rank !== 0 ? rank : left.entryTitle.localeCompare(right.entryTitle)
    })

    // 一次遍历统计每类条数，避免对 findings 逐类各扫一遍。
    const entryCounts: Map<AuditIssueType, number> = new Map()
    for (const finding of findings) {
      const counted: number | undefined = entryCounts.get(finding.type)
      entryCounts.set(finding.type, counted === undefined ? 1 : counted + 1)
    }

    const categories: AuditCategorySummary[] = CATEGORY_ORDER.map(
      (type: AuditIssueType): AuditCategorySummary => {
        const counted: number | undefined = entryCounts.get(type)
        const entryCount: number = counted === undefined ? 0 : counted
        const count: number = type === AuditIssueType.DuplicateEntry ? duplicatedGroups : entryCount
        return {
          type: type,
          severity: auditSeverityOf(type),
          count: count,
          entryCount: entryCount,
          available: type !== AuditIssueType.Breached,
        }
      })

    return {
      score: this.score(categories),
      findings: findings,
      categories: categories,
      scannedEntries: entries.length,
      scannedAt: now,
    }
  }

  // 重复条目一组内每个条目各出一条 finding，便于列表行打开条目；分类计数按组统计。
  private pushDuplicateFindings(buckets: Map<string, VaultEntry[]>, findings: AuditFinding[]): number {
    let groups: number = 0
    buckets.forEach((bucket: VaultEntry[]) => {
      if (bucket.length < 2) {
        return
      }
      groups++
      for (const entry of bucket) {
        findings.push(this.finding(AuditIssueType.DuplicateEntry, entry,
          `与另外 ${bucket.length - 1} 个条目重复`,
          bucket.filter((item: VaultEntry) => item.uuid !== entry.uuid)
            .map((item: VaultEntry) => item.uuid)))
      }
    })
    return groups
  }

  private finding(type: AuditIssueType, entry: VaultEntry, evidence: string,
    relatedEntryUuids: string[] = []): AuditFinding {
    return {
      id: `${type}:${entry.uuid}`,
      type: type,
      severity: auditSeverityOf(type),
      entryUuid: entry.uuid,
      entryTitle: entry.title.length > 0 ? entry.title : '未命名条目',
      evidence: evidence,
      relatedEntryUuids: relatedEntryUuids,
    }
  }

  private score(categories: AuditCategorySummary[]): number {
    let deduction: number = 0
    for (const category of categories) {
      if (!category.available) {
        continue
      }
      const penalty: number = severityPenalty(category.severity)
      const cap: number = severityCap(category.severity)
      deduction += Math.min(cap, penalty * category.count)
    }
    return Math.max(0, Math.min(100, Math.round(100 - deduction)))
  }
}
