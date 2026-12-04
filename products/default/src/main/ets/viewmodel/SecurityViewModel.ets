import {
  AUDIT_CATEGORY_ORDER,
  AuditCategorySummary,
  AuditFinding,
  AuditIssueType,
  AuditSeverity,
  LocalSecurityAuditService,
  SecurityAuditReport,
  VaultEntry,
} from '@ohos/common'
import { LogUtil } from '@pura/harmony-utils'
import { stageOneVaultStore } from '../model/StageOneVaultStore'
import { appSessionState } from '../state/AppSessionState'

export enum SecurityOverviewState {
  Normal = 'normal',
  NoRisk = 'no_risk',
  Failed = 'failed',
  Empty = 'empty',
}

// 概览分类行：名称、图标、计数文案与标签语气都由审计结果映射，UI 不重复判断。
export interface SecurityCategoryRow {
  type: AuditIssueType
  name: Resource
  icon: Resource
  countText: ResourceStr
  severity: AuditSeverity
  enabled: boolean
}

// 审计原始结果：一条 finding 一项风险，可能多条指向同一个条目。
interface SecurityRiskFinding {
  id: string
  entryUuid: string
  type: AuditIssueType
  title: string
  evidence: string
  severity: AuditSeverity
  groupUuid: string
  lastModifiedAt: number
}

// 列表一行对应一个条目：该条目在当前筛选下的全部风险合并进同一行。
export interface SecurityRiskRow {
  id: string
  entryUuid: string
  title: string
  // 最高优先级的一条证据；其余条数由 moreCount 表达。
  evidence: string
  moreCount: number
  severity: AuditSeverity
  groupUuid: string
  lastModifiedAt: number
}

export interface SecurityRiskFilters {
  severity: AuditSeverity | undefined
  type: AuditIssueType | undefined
  // 分组筛选命中该组及全部后代组；空数组表示不按分组筛选。
  groupUuids: string[]
}

const AUDIT: LocalSecurityAuditService = new LocalSecurityAuditService()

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

function typeRank(type: AuditIssueType): number {
  return AUDIT_CATEGORY_ORDER.indexOf(type)
}

// 合并行的证据优先级：先比严重度，同严重度按分类顺序取更靠前的一条。
function isHigherPriority(finding: SecurityRiskFinding, severity: AuditSeverity, type: AuditIssueType): boolean {
  const severityDelta: number = severityRank(finding.severity) - severityRank(severity)
  return severityDelta !== 0 ? severityDelta < 0 : typeRank(finding.type) < typeRank(type)
}

// 类型 → 名称：概览卡片与类型筛选菜单共用同一份映射。
export function issueTypeLabel(type: AuditIssueType): Resource {
  switch (type) {
    case AuditIssueType.Breached:
      return $r('app.string.security_category_breached')
    case AuditIssueType.WeakPassword:
      return $r('app.string.security_category_weak')
    case AuditIssueType.ReusedPassword:
      return $r('app.string.security_category_reused')
    case AuditIssueType.OldPassword:
      return $r('app.string.security_category_old')
    case AuditIssueType.ExpiredItem:
      return $r('app.string.security_category_expired')
    case AuditIssueType.DuplicateEntry:
      return $r('app.string.security_category_duplicate')
    case AuditIssueType.InsecureHttp:
      return $r('app.string.security_category_http')
    default:
      return $r('app.string.security_category_missing_totp')
  }
}

// 分类图标是双色 SVG：按分类自己的严重度取色，0 项与未检测用中性版本。
// 每个图标两套（语义色 / 中性），深浅主题各一份，见 tools/icon-migration/generate_security_icons.py。
function categoryIcon(type: AuditIssueType, active: boolean): Resource {
  switch (type) {
    case AuditIssueType.Breached:
      return active ? $r('app.media.security_breach_critical') : $r('app.media.security_breach_neutral')
    case AuditIssueType.WeakPassword:
      return active ? $r('app.media.security_weak_warning') : $r('app.media.security_weak_neutral')
    case AuditIssueType.ReusedPassword:
      return active ? $r('app.media.security_reused_warning') : $r('app.media.security_reused_neutral')
    case AuditIssueType.OldPassword:
      return active ? $r('app.media.security_old_hint') : $r('app.media.security_old_neutral')
    case AuditIssueType.ExpiredItem:
      return active ? $r('app.media.security_expired_warning') : $r('app.media.security_expired_neutral')
    case AuditIssueType.DuplicateEntry:
      return active ? $r('app.media.security_duplicate_warning') : $r('app.media.security_duplicate_neutral')
    case AuditIssueType.InsecureHttp:
      return active ? $r('app.media.security_http_warning') : $r('app.media.security_http_neutral')
    default:
      return active ? $r('app.media.security_totp_hint') : $r('app.media.security_totp_neutral')
  }
}

@ObservedV2
export class SecurityViewModel {
  @Trace state: SecurityOverviewState = SecurityOverviewState.Empty
  @Trace score: number = 0
  @Trace scannedEntries: number = 0
  @Trace scannedAt: number = 0
  @Trace categories: SecurityCategoryRow[] = []
  @Trace findings: SecurityRiskFinding[] = []
  @Trace totalFindings: number = 0

  // 每次进入安全中心或保险库数据变化后重扫；本地审计为毫秒级，不做持久化。
  refresh(): void {
    if (appSessionState.vaultLocked) {
      this.clear()
      return
    }
    const entries: VaultEntry[] = stageOneVaultStore.entries()
    this.scannedEntries = entries.length
    if (entries.length === 0) {
      this.state = SecurityOverviewState.Empty
      this.categories = []
      this.findings = []
      this.totalFindings = 0
      return
    }
    try {
      const report: SecurityAuditReport = AUDIT.audit(entries, Date.now())
      this.applyReport(report)
    } catch (error) {
      // 本地审计理论上不失败；一旦失败保留旧结果并置失败态，与设计稿一致。
      LogUtil.error(`安全检测失败，错误=${error}`)
      this.state = SecurityOverviewState.Failed
    }
  }

  private clear(): void {
    this.state = SecurityOverviewState.Empty
    this.score = 0
    this.scannedEntries = 0
    this.scannedAt = 0
    this.categories = []
    this.findings = []
    this.totalFindings = 0
  }

  private applyReport(report: SecurityAuditReport): void {
    this.score = report.score
    this.scannedAt = report.scannedAt
    this.scannedEntries = report.scannedEntries
    this.totalFindings = report.findings.length
    this.categories = report.categories.map((category: AuditCategorySummary): SecurityCategoryRow => {
      const active: boolean = category.available && category.count > 0
      return {
        type: category.type,
        name: issueTypeLabel(category.type),
        icon: categoryIcon(category.type, active),
        countText: this.countText(category),
        severity: category.severity,
        enabled: active,
      }
    })
    this.findings = report.findings.map((finding: AuditFinding): SecurityRiskFinding => {
      const entry: VaultEntry = stageOneVaultStore.entry(finding.entryUuid)
      return {
        id: finding.id,
        entryUuid: finding.entryUuid,
        type: finding.type,
        title: finding.entryTitle,
        evidence: finding.evidence,
        severity: finding.severity,
        groupUuid: entry.groupUuid,
        lastModifiedAt: entry.lastModifiedAt,
      }
    })
    this.state = report.findings.length === 0 ? SecurityOverviewState.NoRisk : SecurityOverviewState.Normal
  }

  private countText(category: AuditCategorySummary): ResourceStr {
    if (!category.available) {
      return $r('app.string.security_undetected')
    }
    if (category.type === AuditIssueType.DuplicateEntry) {
      return $r('app.string.security_summary_groups', category.count, category.entryCount)
    }
    return $r('app.string.security_summary_items', category.count, category.entryCount)
  }

  // 风险列表筛选：严重度、类型与分组叠加；预设类型从概览行带入。
  // 结果按条目合并：同一条目在当前筛选下只占一行，证据取优先级最高的一条，其余计入 moreCount。
  filteredFindings(filters: SecurityRiskFilters): SecurityRiskRow[] {
    const groups: Set<string> = new Set(filters.groupUuids)
    const visible: SecurityRiskFinding[] = this.findings.filter((row: SecurityRiskFinding) => {
      if (filters.severity !== undefined && row.severity !== filters.severity) {
        return false
      }
      if (filters.type !== undefined && row.type !== filters.type) {
        return false
      }
      return groups.size === 0 || groups.has(row.groupUuid)
    })
    const rows: SecurityRiskRow[] = []
    const indexByEntry: Map<string, number> = new Map()
    // 每行当前证据对应的类型，用于同严重度时按分类顺序挑证据；不进入行模型，列表不展示类型。
    const topTypes: AuditIssueType[] = []
    for (const finding of visible) {
      const index: number | undefined = indexByEntry.get(finding.entryUuid)
      if (index === undefined) {
        indexByEntry.set(finding.entryUuid, rows.length)
        topTypes.push(finding.type)
        rows.push({
          id: finding.entryUuid,
          entryUuid: finding.entryUuid,
          title: finding.title,
          evidence: finding.evidence,
          moreCount: 0,
          severity: finding.severity,
          groupUuid: finding.groupUuid,
          lastModifiedAt: finding.lastModifiedAt,
        })
        continue
      }
      const row: SecurityRiskRow = rows[index]
      row.moreCount++
      if (isHigherPriority(finding, row.severity, topTypes[index])) {
        row.severity = finding.severity
        row.evidence = finding.evidence
        topTypes[index] = finding.type
      }
    }
    return rows
  }
}

export const securityViewModel: SecurityViewModel = new SecurityViewModel()
